# alu_rtype.s - every R-type ALU op with signed/unsigned corner operands
        addi x1, x0, -1         # x1 = 0xFFFFFFFF (-1)
        addi x2, x0, 1          # x2 = 1
        addi x3, x0, -8         # x3 = 0xFFFFFFF8
        addi x4, x0, 3          # x4 = 3
        add  x5, x1, x2         # -1 + 1 = 0
        sub  x6, x2, x1         # 1 - (-1) = 2
        and  x7, x1, x4         # 0xF...F & 3 = 3
        or   x8, x2, x3         # 1 | -8 = 0xFFFFFFF9
        xor  x9, x1, x4         # ~3 = 0xFFFFFFFC
        sll  x10, x2, x4        # 1 << 3 = 8
        srl  x11, x1, x4        # 0xFFFFFFFF >> 3 = 0x1FFFFFFF
        sra  x12, x1, x4        # -1 >>> 3 = -1
        sra  x13, x3, x2        # -8 >>> 1 = -4
        slt  x14, x1, x2        # -1 < 1 (signed) = 1
        slt  x15, x2, x1        # 1 < -1 (signed) = 0
        sltu x16, x2, x1        # 1 < 0xFFFFFFFF (unsigned) = 1
        sltu x17, x1, x2        # 0xFFFFFFFF < 1 (unsigned) = 0
done:   beq  x0, x0, done
