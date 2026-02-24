clear -all
# check_cov -init -type all  

analyze -sv -f ../core/Flist.cva6
analyze -sv [glob ../core/*.sv]
analyze -sv [glob ../core/frontend/*.sv]
analyze -sv [glob ../core/cache_subsystem/*.sv]
analyze -sv [glob ./prop/isa.sv]

# top module of DUV
elaborate -top cva6

# setup global clocks and resets
clock clk_i
reset ~rst_ni

# avoid debug mode
assume {id_stage_i.debug_req_i == 1'b0}
# avoid exception
assume {i_frontend.ex_valid_i == 1'b0}

assume {i_frontend.i_instr_queue.instr_i == formaltest.rvfi_input_insn} 

assume {i_frontend.boot_addr_i == 64'd0}

# optional assume constrain

set_prove_time_limit 5000000s
#set_prove_time_limit 500s

prove -all