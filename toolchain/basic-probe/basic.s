; Prova di idoneita': le primitive che un BASIC non puo' non avere.
; mul16 e div16 esercitano la catena di carry attraverso la memoria, che e' il
; punto in cui questa ISA e' meno ovvia: nessuno scorrimento agisce in memoria,
; quindi un valore a 32 bit si scorre una meta' alla volta passando da AC.
;
; 36-37 m (moltiplicando / divisore)   38-39 n (moltiplicatore / dividendo)
; 40-41 P basso  42-43 P alto          44 contatore
; 46-47 quoziente                      48-49 resto

        .advance 0xC000

reset:  JSR     prove
        LDA     #0xA5
        STA     >0x8000
halt:   BRA     halt

; ---- mul16: m * n -> P a 32 bit
mul16:  LDA     #0
        STA     40
        STA     42
        LDC     #16
        STC     44
.loop:  LDA     40              ; P <<= 1, 32 bit, il carry attraversa la memoria
        ASL
        STA     40
        LDA     42
        ROL                     ; entra il bit uscito dalla meta' bassa
        STA     42
        LDA     38              ; n <<= 1, C = vecchio bit 15
        ASL
        STA     38
        BCC     .skip
        LDA     40              ; P += m, 32 bit
        ADD     36
        STA     40
        LDA     42
        ADC     #0
        STA     42
.skip:  DECC    44
        BNE     .loop
        RET

; ---- div16: n / m -> quoziente in 46, resto in 48
div16:  LDA     #0
        STA     48              ; resto = 0
        LDA     38
        STA     46              ; quoziente = dividendo, viene scorrito via
        LDC     #16
        STC     44
.loop:  LDA     46              ; Q <<= 1, C = bit uscente
        ASL
        STA     46
        LDA     48              ; R = (R << 1) | C
        ROL
        BCS     .sub            ; R e' uscito dai 16 bit: certamente >= m
        CMP     36
        BCC     .nosub
.sub:   SUB     36
        INC     46              ; bit 0 del quoziente, appena liberato dall'ASL
.nosub: STA     48
        DECC    44
        BNE     .loop
        RET

; ---- banco di prova
prove:  LDA     #1234
        STA     36
        LDA     #5678
        STA     38
        JSR     mul16
        LDA     40
        STA     >0x0200         ; 1234*5678 = 7006652 = 0x6AE23C
        LDA     42
        STA     >0x0202
        LDA     #10
        STA     36
        LDA     #7000
        STA     38
        JSR     div16
        LDA     46
        STA     >0x0204         ; 700
        LDA     48
        STA     >0x0206         ; 0
        LDA     #37
        STA     36
        LDA     #65535
        STA     38
        JSR     div16
        LDA     46
        STA     >0x0208         ; 1771
        LDA     48
        STA     >0x020A         ; 8
        RET

        .advance 0xFFF8
        .dw reset, reset, reset, reset
