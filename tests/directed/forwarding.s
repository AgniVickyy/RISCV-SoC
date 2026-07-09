# forwarding.s - RAW hazards at producer->consumer distances 1, 2, 3
#   distance 1  -> EX/MEM forward (forwardX=10)
#   distance 2  -> MEM/WB forward (forwardX=01)
#   distance 3  -> regfile write-through bypass (BUG-06 path)
        addi x1, x0, 100        # producer
        add  x2, x1, x1         # dist-1 on x1 : 200
        add  x3, x2, x1         # x2 dist-1, x1 dist-2 : 300
        add  x4, x3, x2         # 500
        addi x5, x0, 7
        nop
        add  x6, x5, x5         # dist-2 on x5 : 14
        addi x7, x0, 9
        nop
        nop
        add  x8, x7, x7         # dist-3 on x7 (write-through) : 18
        addi x9, x0, 1
        add  x10, x9, x0        # 1
        add  x11, x10, x9       # 2  (chain, all dist-1)
        add  x12, x11, x10      # 3
        add  x13, x12, x11      # 5
done:   beq  x0, x0, done
