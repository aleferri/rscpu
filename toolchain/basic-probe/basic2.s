; le altre primitive di un BASIC: tabella di dispatch, ricerca in tabella
; di parole chiave, copia di blocco, accesso a variabile indicizzata
        .advance 0xC000
reset:  JSR     dispatch
        JSR     lookup
        JSR     varaddr
        LDA     #0xA5
        STA     >0x8000
h:      BRA     h

; ---- dispatch: salto calcolato da una tabella in ROM
dispatch:
        LDA     ##tabella
        STA     0
        LDA     #2              ; terza voce
        ASL                     ; indice in byte
        TAB
        LDA     (0),BP          ; indirizzo della routine
        TAB
        JMP     BP              ; salta: la routine ritorna al chiamante di dispatch

st0:    LDA     #100
        STA     >0x0300
        RET
st1:    LDA     #101
        STA     >0x0300
        RET
st2:    LDA     #102
        STA     >0x0300         ; atteso: questa
        RET
tabella: .dw st0, st1, st2

; ---- lookup: confronta una parola con una tabella di parole chiave
lookup: LDA     ##parola
        STA     0
        LDA     ##chiave
        STA     2
        LDA     #0
        TAB
.cmp:   LDC     (0),BP
        CMPC    (2),BP
        BNE     .diverse
        CMPC    #0
        BEQ     .uguali
        ADDB    #1
        BRA     .cmp
.uguali:LDA     #1
        STA     >0x0302         ; atteso 1
        RET
.diverse:
        LDA     #0
        STA     >0x0302
        RET
parola: .db "PRINT", 0
chiave: .db "PRINT", 0

; ---- varaddr: indirizzo della variabile 'C' in una tabella di 26 word
varaddr:
        LDA     #0x0400         ; la tabella delle variabili sta in RAM
        STA     4               ; la base va in memoria: ADD non ha immediato a 16 bit
        LDC     #67             ; 'C'
        SUBC    #65             ; - 'A' = 2
        TCB
        TBA
        ASL                     ; 2 * indice
        ADD     4               ; + base
        TAB
        LDA     #4242
        STA     (BP)            ; scrive nella variabile
        LDA     #0x0400
        STA     0
        LDA     (0),4           ; rilegge con offset 4 = 2 word
        STA     >0x0304         ; atteso 4242
        RET
        .advance 0xFFF8
        .dw reset, reset, reset, reset
