; galactica.asm -- battle computer pictures for the 4014 (boot image, ports 80h/81h), made by tekpics.py.
; Sends STREAM to the video terminal, over and over.  A byte 0FFh waits for a key.
; The bytes go out one every 0.5 ms (at 25 MHz), as on a line of 19200 baud; a key while a picture
; is being drawn changes to full speed and back.
        .Z80
        ORG 0
        DI
        LD SP,0FF00h
AGAIN:  LD HL,STREAM
        LD BC,LENGTH
NEXT:   LD A,(HL)
        INC A
        JR NZ,SEND
WAIT:   IN A,(80h)
        RRCA
        JR NC,WAIT
        IN A,(81h)
        LD A,1
        LD (SLOW),A
        JR DONE
SEND:   IN A,(80h)
        RRCA
        JR NC,NOKEY
        IN A,(81h)
        LD A,(SLOW)
        XOR 1
        LD (SLOW),A
NOKEY:  LD A,(SLOW)
        OR A
        JR Z,ROOM
        LD DE,470
DELAY:  DEC DE
        LD A,D
        OR E
        JR NZ,DELAY
ROOM:   IN A,(80h)
        AND 2
        JR Z,ROOM
        LD A,(HL)
        OUT (81h),A
DONE:   INC HL
        DEC BC
        LD A,B
        OR C
        JR NZ,NEXT
        JR AGAIN
SLOW:   DB 1
        INCLUDE galactica.inc
        END
