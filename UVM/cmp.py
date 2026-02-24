#!/usr/bin/env python3
"""
CVA6 RVFI Trace vs Spike ISS Log Comparison Script

Compares instruction execution traces between CVA6 RVFI trace and Spike ISS log.
Checks:
- Instruction execution order (PC sequence)
- Register update values
- Memory read/write results

Outputs results to comparison_results.csv
"""

import re
import sys
import csv
from dataclasses import dataclass
from typing import Optional, List, Tuple
from pathlib import Path


@dataclass
class Instruction:
    """Represents a single instruction execution"""
    pc: int
    instr: int
    reg_write: Optional[Tuple[str, int]] = None  # (register_name, value)
    mem_addr: Optional[int] = None
    mem_data: Optional[int] = None
    mem_type: Optional[str] = None  # 'read' or 'write'
    line_num: int = 0

    def __str__(self):
        s = f"PC=0x{self.pc:016x} INSTR=0x{self.instr:08x}"
        if self.reg_write:
            reg, val = self.reg_write
            s += f" {reg}=0x{val:016x}"
        if self.mem_addr is not None:
            s += f" MEM_{self.mem_type.upper()}[0x{self.mem_addr:016x}]=0x{self.mem_data:016x}"
        return s


class RVFIParser:
    """Parser for CVA6 RVFI trace format"""

    # Pattern: core   0: 0x0000000080000000 (0xf14022f3) DASM(f14022f3)
    INSTR_PATTERN = re.compile(
        r'core\s+\d+:\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)'
    )

    # Pattern: 3 0x0000000080000000 (0xf14022f3) x 5 0x0000000000000000
    REG_PATTERN = re.compile(
        r'3\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)\s+x\s*(\d+)\s+0x([0-9a-fA-F]+)'
    )

    # Pattern for memory access (if present in RVFI)
    # Example: 3 0x0000000080001000 (0x00a02023) mem 0x80001000 0x0000000000000001
    MEM_PATTERN = re.compile(
        r'3\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)\s+mem\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)'
    )

    @staticmethod
    def parse(filepath: str) -> List[Instruction]:
        """Parse RVFI trace file"""
        instructions = []

        with open(filepath, 'r') as f:
            lines = f.readlines()

        i = 0
        while i < len(lines):
            line = lines[i].strip()

            # Skip empty lines
            if not line:
                i += 1
                continue

            # Try to match instruction line
            match = RVFIParser.INSTR_PATTERN.search(line)
            if match:
                pc = int(match.group(1), 16)
                instr = int(match.group(2), 16)

                instr_obj = Instruction(pc=pc, instr=instr, line_num=i+1)

                # Check next line for register write
                if i + 1 < len(lines):
                    next_line = lines[i + 1].strip()

                    # Try register write pattern
                    reg_match = RVFIParser.REG_PATTERN.search(next_line)
                    if reg_match:
                        reg_pc = int(reg_match.group(1), 16)
                        reg_instr = int(reg_match.group(2), 16)
                        reg_num = int(reg_match.group(3))
                        reg_val = int(reg_match.group(4), 16)

                        # Verify it matches current instruction
                        if reg_pc == pc and reg_instr == instr:
                            instr_obj.reg_write = (f"x{reg_num}", reg_val)
                            i += 1  # Skip next line

                    # Try memory access pattern
                    mem_match = RVFIParser.MEM_PATTERN.search(next_line)
                    if mem_match:
                        mem_pc = int(mem_match.group(1), 16)
                        mem_instr = int(mem_match.group(2), 16)
                        mem_addr = int(mem_match.group(3), 16)
                        mem_data = int(mem_match.group(4), 16)

                        if mem_pc == pc and mem_instr == instr:
                            instr_obj.mem_addr = mem_addr
                            instr_obj.mem_data = mem_data
                            # Determine if it's load or store from instruction
                            instr_obj.mem_type = "read" if ((instr >> 0) & 0x7F) == 0x03 else "write"
                            i += 1

                instructions.append(instr_obj)

            i += 1

        return instructions


class SpikeParser:
    """Parser for Spike ISS log format"""

    # Pattern: core   0: 0x0000000080000000 (0xf14022f3) csrr    t0, mhartid
    INSTR_PATTERN = re.compile(
        r'core\s+\d+:\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)\s+'
    )

    # Pattern: core   0: 3 0x0000000080000000 (0xf14022f3) x5  0x0000000000000000
    REG_PATTERN = re.compile(
        r'core\s+\d+:\s+3\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)\s+x(\d+)\s+0x([0-9a-fA-F]+)'
    )

    # Pattern for memory access
    # core   0: 3 0x0000000080001000 (0x00a02023) mem 0x80001000 0x0000000000000001
    MEM_PATTERN = re.compile(
        r'core\s+\d+:\s+3\s+0x([0-9a-fA-F]+)\s+\(0x([0-9a-fA-F]+)\)\s+mem\s+0x([0-9a-fA-F]+)\s+0x([0-9a-fA-F]+)'
    )

    @staticmethod
    def parse(filepath: str) -> List[Instruction]:
        """Parse Spike ISS log file"""
        instructions = []

        with open(filepath, 'r') as f:
            lines = f.readlines()

        i = 0
        while i < len(lines):
            line = lines[i].strip()

            # Skip empty lines, make output, and special markers
            if (not line or
                line.startswith('make[') or
                line.startswith('LD_LIBRARY_PATH') or
                line.startswith('[SPIKE-TANDEM]') or
                line.startswith('core   0: >>>>')):
                i += 1
                continue

            # Try to match instruction line
            match = SpikeParser.INSTR_PATTERN.search(line)
            if match:
                pc = int(match.group(1), 16)
                instr = int(match.group(2), 16)

                instr_obj = Instruction(pc=pc, instr=instr, line_num=i+1)

                # Check next line for register write
                if i + 1 < len(lines):
                    next_line = lines[i + 1].strip()

                    # Try register write pattern
                    reg_match = SpikeParser.REG_PATTERN.search(next_line)
                    if reg_match:
                        reg_pc = int(reg_match.group(1), 16)
                        reg_instr = int(reg_match.group(2), 16)
                        reg_num = int(reg_match.group(3))
                        reg_val = int(reg_match.group(4), 16)

                        # Verify it matches current instruction
                        if reg_pc == pc and reg_instr == instr:
                            instr_obj.reg_write = (f"x{reg_num}", reg_val)
                            i += 1  # Skip next line

                    # Try memory access pattern
                    mem_match = SpikeParser.MEM_PATTERN.search(next_line)
                    if mem_match:
                        mem_pc = int(mem_match.group(1), 16)
                        mem_instr = int(mem_match.group(2), 16)
                        mem_addr = int(mem_match.group(3), 16)
                        mem_data = int(mem_match.group(4), 16)

                        if mem_pc == pc and mem_instr == instr:
                            instr_obj.mem_addr = mem_addr
                            instr_obj.mem_data = mem_data
                            instr_obj.mem_type = "read" if ((instr >> 0) & 0x7F) == 0x03 else "write"
                            i += 1

                instructions.append(instr_obj)

            i += 1

        return instructions


class TraceComparator:
    """Compare two instruction traces"""

    def __init__(self, rvfi_trace: List[Instruction], spike_trace: List[Instruction], output_csv: str = "comparison_results.csv"):
        self.rvfi_trace = rvfi_trace
        self.spike_trace = spike_trace
        self.errors = []
        self.warnings = []
        self.output_csv = output_csv
        self.csv_rows = []

    def compare(self) -> bool:
        """
        Compare traces and return True if they match, False otherwise
        Outputs results to CSV file
        """
        print(f"RVFI Trace:  {len(self.rvfi_trace)} instructions")
        print(f"Spike Trace: {len(self.spike_trace)} instructions")
        print()

        # Find starting point (both traces should start at same PC)
        rvfi_start = self._find_common_start()
        spike_start = self._find_common_start_spike()

        if rvfi_start is None or spike_start is None:
            self.errors.append("ERROR: Cannot find common starting point between traces")
            return False

        print(f"Starting comparison from:")
        print(f"  RVFI:  PC=0x{self.rvfi_trace[rvfi_start].pc:016x}")
        print(f"  Spike: PC=0x{self.spike_trace[spike_start].pc:016x}")
        print()

        # Initialize CSV rows with header
        self.csv_rows = []

        # Compare instructions
        max_len = min(len(self.rvfi_trace) - rvfi_start, len(self.spike_trace) - spike_start)
        match_count = 0
        total_errors = 0

        for i in range(max_len):
            rvfi_idx = rvfi_start + i
            spike_idx = spike_start + i

            rvfi_instr = self.rvfi_trace[rvfi_idx]
            spike_instr = self.spike_trace[spike_idx]

            # Initialize row data
            row = {
                'Index': i,
                'RVFI_Line': rvfi_instr.line_num,
                'Spike_Line': spike_instr.line_num,
                'RVFI_PC': f'0x{rvfi_instr.pc:016x}',
                'Spike_PC': f'0x{spike_instr.pc:016x}',
                'PC_Match': 'PASS',
                'RVFI_Instr': f'0x{rvfi_instr.instr:08x}',
                'Spike_Instr': f'0x{spike_instr.instr:08x}',
                'Instr_Match': 'PASS',
                'RVFI_Reg_Write': '',
                'Spike_Reg_Write': '',
                'Reg_Match': 'N/A',
                'RVFI_Mem_Addr': '',
                'Spike_Mem_Addr': '',
                'RVFI_Mem_Data': '',
                'Spike_Mem_Data': '',
                'Mem_Match': 'N/A',
                'Overall_Result': 'PASS',
                'Error_Details': ''
            }

            errors_this_instr = []

            # Compare PC
            if rvfi_instr.pc != spike_instr.pc:
                row['PC_Match'] = 'FAIL'
                row['Overall_Result'] = 'FAIL'
                errors_this_instr.append('PC mismatch')
                total_errors += 1

            # Compare instruction encoding
            if rvfi_instr.instr != spike_instr.instr:
                row['Instr_Match'] = 'FAIL'
                row['Overall_Result'] = 'FAIL'
                errors_this_instr.append('Instruction encoding mismatch')
                total_errors += 1

            # Compare register writes
            if rvfi_instr.reg_write:
                row['RVFI_Reg_Write'] = f'{rvfi_instr.reg_write[0]}=0x{rvfi_instr.reg_write[1]:016x}'
            if spike_instr.reg_write:
                row['Spike_Reg_Write'] = f'{spike_instr.reg_write[0]}=0x{spike_instr.reg_write[1]:016x}'

            if rvfi_instr.reg_write is not None or spike_instr.reg_write is not None:
                row['Reg_Match'] = 'PASS'
                if rvfi_instr.reg_write != spike_instr.reg_write:
                    row['Reg_Match'] = 'FAIL'
                    row['Overall_Result'] = 'FAIL'
                    if rvfi_instr.reg_write is None:
                        errors_this_instr.append('Register write missing in RVFI')
                    elif spike_instr.reg_write is None:
                        errors_this_instr.append('Unexpected register write in RVFI')
                    else:
                        errors_this_instr.append('Register value mismatch')
                    total_errors += 1

            # Compare memory accesses
            if rvfi_instr.mem_addr is not None:
                row['RVFI_Mem_Addr'] = f'0x{rvfi_instr.mem_addr:016x}'
                row['RVFI_Mem_Data'] = f'0x{rvfi_instr.mem_data:016x}' if rvfi_instr.mem_data else ''
            if spike_instr.mem_addr is not None:
                row['Spike_Mem_Addr'] = f'0x{spike_instr.mem_addr:016x}'
                row['Spike_Mem_Data'] = f'0x{spike_instr.mem_data:016x}' if spike_instr.mem_data else ''

            if rvfi_instr.mem_addr is not None or spike_instr.mem_addr is not None:
                row['Mem_Match'] = 'PASS'
                if rvfi_instr.mem_addr != spike_instr.mem_addr:
                    row['Mem_Match'] = 'FAIL'
                    row['Overall_Result'] = 'FAIL'
                    errors_this_instr.append('Memory address mismatch')
                    total_errors += 1
                elif rvfi_instr.mem_data != spike_instr.mem_data and rvfi_instr.mem_addr is not None:
                    row['Mem_Match'] = 'FAIL'
                    row['Overall_Result'] = 'FAIL'
                    errors_this_instr.append('Memory data mismatch')
                    total_errors += 1

            # Set error details
            row['Error_Details'] = '; '.join(errors_this_instr) if errors_this_instr else ''

            # Add row to CSV
            self.csv_rows.append(row)

            if row['Overall_Result'] == 'PASS':
                match_count += 1

        # Write CSV file
        self._write_csv()

        # Print summary
        print("=" * 80)
        print("COMPARISON SUMMARY")
        print("=" * 80)
        print(f"Instructions compared: {max_len}")
        print(f"Matching instructions: {match_count}")
        print(f"Failed instructions:   {max_len - match_count}")
        print(f"Total errors found:    {total_errors}")
        print(f"Results written to:    {self.output_csv}")
        print()

        return total_errors == 0

    def _write_csv(self):
        """Write comparison results to CSV file"""
        if not self.csv_rows:
            print("Warning: No data to write to CSV")
            return

        fieldnames = [
            'Index', 'RVFI_Line', 'Spike_Line',
            'RVFI_PC', 'Spike_PC', 'PC_Match',
            'RVFI_Instr', 'Spike_Instr', 'Instr_Match',
            'RVFI_Reg_Write', 'Spike_Reg_Write', 'Reg_Match',
            'RVFI_Mem_Addr', 'Spike_Mem_Addr',
            'RVFI_Mem_Data', 'Spike_Mem_Data', 'Mem_Match',
            'Overall_Result', 'Error_Details'
        ]

        with open(self.output_csv, 'w', newline='') as csvfile:
            writer = csv.DictWriter(csvfile, fieldnames=fieldnames)
            writer.writeheader()
            writer.writerows(self.csv_rows)

        print(f"CSV file written: {self.output_csv}")

    def _find_common_start(self) -> Optional[int]:
        """Find the first instruction at 0x80000000 in RVFI trace"""
        for idx, instr in enumerate(self.rvfi_trace):
            if instr.pc == 0x80000000:
                return idx
        return 0  # Fallback to start

    def _find_common_start_spike(self) -> Optional[int]:
        """Find the first instruction at 0x80000000 in Spike trace"""
        for idx, instr in enumerate(self.spike_trace):
            if instr.pc == 0x80000000:
                return idx
        return 0  # Fallback to start


def main():
    """Main entry point"""
    if len(sys.argv) < 3:
        print("Usage: trace_compare.py <rvfi_trace> <spike_log> [output_csv]")
        print()
        print("Arguments:")
        print("  rvfi_trace  - CVA6 RVFI trace file")
        print("  spike_log   - Spike ISS log file")
        print("  output_csv  - Output CSV file (default: comparison_results.csv)")
        print()
        print("Example:")
        print("  ./trace_compare.py vcs_results/default/vcs.d/trace_rvfi_hart_00.dasm \\")
        print("                     dv_asm/raw_test/spike_sim/riscv_cva6_test.0.log \\")
        print("                     comparison_results.csv")
        sys.exit(1)

    rvfi_file = sys.argv[1]
    spike_file = sys.argv[2]
    output_csv = sys.argv[3] if len(sys.argv) > 3 else "comparison_results.csv"

    # Check files exist
    if not Path(rvfi_file).exists():
        print(f"ERROR: RVFI trace file not found: {rvfi_file}")
        sys.exit(1)

    if not Path(spike_file).exists():
        print(f"ERROR: Spike log file not found: {spike_file}")
        sys.exit(1)

    print("=" * 80)
    print("CVA6 RVFI Trace vs Spike ISS Log Comparator")
    print("=" * 80)
    print(f"RVFI Trace:  {rvfi_file}")
    print(f"Spike Log:   {spike_file}")
    print(f"Output CSV:  {output_csv}")
    print()

    # Parse traces
    print("Parsing RVFI trace...")
    rvfi_trace = RVFIParser.parse(rvfi_file)
    print(f"  Parsed {len(rvfi_trace)} instructions")

    print("Parsing Spike log...")
    spike_trace = SpikeParser.parse(spike_file)
    print(f"  Parsed {len(spike_trace)} instructions")
    print()

    # Compare
    comparator = TraceComparator(rvfi_trace, spike_trace, output_csv)
    result = comparator.compare()

    # Exit with appropriate code
    if result:
        print("✓ TRACES MATCH!")
        sys.exit(0)
    else:
        print("✗ TRACES DIFFER - See CSV for details!")
        sys.exit(1)


if __name__ == "__main__":
    main()
