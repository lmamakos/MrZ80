; tektest.asm -- shows a plot on the 4014, then echoes the keyboard to the video terminal (boot image,
; ports 80h/81h).  The plot is made by tekpics.py.
        .Z80
        ORG 0
        DI
        LD SP,0FF00h
        LD HL,STREAM
        LD BC,LENGTH
NEXT:   IN A,(80h)
        AND 2
        JR Z,NEXT
        LD A,(HL)
        OUT (81h),A
        INC HL
        DEC BC
        LD A,B
        OR C
        JR NZ,NEXT
ECHO:   IN A,(80h)
        RRCA
        JR NC,ECHO
        IN A,(81h)
        LD C,A
        CALL PUT
        LD A,C
        CP 13
        JR NZ,ECHO
        LD C,10
        CALL PUT
        JR ECHO
PUT:    IN A,(80h)
        AND 2
        JR Z,PUT
        LD A,C
        OUT (81h),A
        RET
        INCLUDE tektest.inc
        END
