; ============================================================
; Tiny BASIC per RSCPU
; Sottoinsieme di Palo Alto Tiny BASIC (Dr. Dobb's, maggio 1976).
;
; Niente ricorsione: lo stack ha 16 slot e ne restano 14 (§2.3), ma la
; profondita' dipende dal programma dell'utente e non dall'interprete, quindi
; le espressioni si valutano con due stack in RAM (shunting-yard), che non
; annida chiamate e non ha limite di annidamento delle parentesi.
;
; Allocazione della scratchpad: 35 byte su 64.
; Sette word sono basi di modi indicizzati e non possono uscire da qui, perche'
; il campo D e' a 6 bit. Le variabili fredde stanno nel blocco a COLD dietro
; (2),n: stessa dimensione di istruzione, tre cicli in piu'.
; Con PHA/PLA gli argomenti passano in AC e non serve una variabile per
; conservarli attraverso una chiamata.
;
; Basi, immutabili dopo cold tranne 0-1 e 48-51:
;   0-1    cursore sul testo            base del modo 10
;   2-3    puntatore al blocco freddo   base del modo 11
;   12-13  base stack valori            14-15 base stack operatori
;   16-17  base variabili               18-19 base stack GOSUB
;   48-49  parola chiave per match      50-51 base tabella di dispatch
;
; Stato e argomenti:
;   20-21  record di programma corrente
;   24     indice stack valori          25    indice stack operatori
;   28-29  accumulatore di getnum       30-31 operando B / divisore
;   32-33  operando A / risultato       34-35 resto / prodotto
;   36     contatore aritmetico         38-39 puntatore di readline
;   45     byte di lavoro               46    indice di match
;   52-53  offset della variabile
;
; Blocco freddo, offset da (2):
;   0  2  4  sorgente, destinazione e appoggio di copia
;   6     fine del testo del programma  8  indice stack GOSUB
;   9     conteggio cifre               10 segno
;   11    relazione di IF               12 esito: 1 salto, 2 END
;   13    precedenza in eval
;   14 16 primo e secondo operando di IF
;   18    numero di riga cercato        20 inizio testo nella riga letta
;   22    lunghezza del record
; ============================================================

        .alias TXTBASE  336
        .alias TXTEND   8192        ; 0x2000: limite del testo del programma
        .alias COLD     128          ; 0x0060: blocco freddo, 36 byte dietro (2),n
        .alias FORSTK   9472        ; 0x2500: stack dei FOR, 4 livelli da 10 byte
        .alias FORTOP   9512        ; limite dello stack dei FOR
        .alias VALSTK   8192
        .alias OPSTK    8320
        .alias GOSTK    8448
        .alias LINEBUF  8704
        .alias VARS     8960
        .alias ARRAY    9728        ; 0x2600: array @(), 128 word
        .alias ARRTOP   128         ; indici 0..127
        .alias NUMBUF   9216
        .alias CONDATA  32768
        .alias CONSTAT  32770

        .alias K_LF     10
        .alias K_CR     13
        .alias K_SP     32
        .alias K_QUOTE  34
        .alias K_QUERY  63
        .alias K_SEMI   59
        .alias K_DOT    46
        .alias K_HASH   35
        .alias K_ETX    3           ; Ctrl-C
        .alias RXBUF    9984        ; 0x2700: coda circolare della console
        .alias RXSIZE   32          ; 32 byte
        .alias K_AT     64
        .alias F_ABS    1           ; marcatori delle funzioni sullo stack
        .alias F_RND    2           ; degli operatori: precedenza 3
        .alias F_AT     3
        .alias K_LPAR   40
        .alias K_RPAR   41
        .alias K_STAR   42
        .alias K_PLUS   43
        .alias K_COMMA  44
        .alias K_MINUS  45
        .alias K_SLASH  47
        .alias K_ZERO   48
        .alias K_NINE   57
        .alias K_LT     60
        .alias K_EQ     61
        .alias K_GT     62
        .alias K_A      65
        .alias K_Z      90

        .advance 0xC000

; ============================================================
reset:  JSR     cold
        SEI                         ; la console e' interrotta
mainl:  LDA     #0
        STA     20                  ; nessun record: siamo in modo diretto
        LDC     59
        ORC     #1                  ; la finestra si apre prima del prompt
        STC     59
        LDC     #K_GT
        JSR     putc
        JSR     readline
        LDA     #LINEBUF
        STA     0
        JSR     skipsp
        JSR     peekc
        BCHZ    mainl
        CMPC    #K_ZERO
        BCC     .cmd
        CMPC    #K_NINE
        BEQ     .store
        BCS     .cmd
.store: JSR     storeline
        JMP     mainl
.cmd:   JSR     execline
        JMP     mainl

cold:   LDA     #COLD
        STA     2                   ; P2 punta al blocco delle variabili fredde
        LDA     #VALSTK
        STA     12
        LDA     #OPSTK
        STA     14
        LDA     #VARS
        STA     16
        LDA     #GOSTK
        STA     18
        LDA     #FORSTK
        STA     22                  ; cima dello stack dei FOR
        STA     (2),30              ; e la sua base, per il confronto in NEXT
        LDA     #FORTOP
        STA     (2),32              ; il suo limite, per il confronto in FOR
        LDA     #ARRAY
        STA     54                  ; base dell'array @()
        LDA     #0x1234
        STA     40                  ; seme del generatore pseudocasuale
        LDC     #6
        STC     (2),40              ; larghezza di campo iniziale
        LDA     #RXBUF
        STA     56                  ; base della coda della console
        LDC     #0
        STC     42
        STC     43                  ; coda vuota
        LDA     #TXTBASE
        STA     (2),6
        LDB     (2),6
        STZ     (BP)                ; testo vuoto: numero di riga zero
        LDC     #0
        STC     (2),8
        LDB     16
        LDC     #52
        STC     36
.clr:   STZC    (BP)
        ADDB    #1
        DECC    36
        BNE     .clr
        RET

; ============================================================
; console
; ============================================================
; la console con le forme assolute di CH: 3 byte e 7 cicli, e nessuno slot
; puntatore da tenere occupato. Prima servivano LDA #CONDATA e STA 2.
putc:   STC     >CONDATA
        RET

; ---- ; ---- ; ---- getc: prende dalla coda riempita dall'handler
getc:
; WAIT si sveglia a ogni interrupt, non solo a quello che accoda un
; carattere, quindi la prova va dentro il ciclo e non al posto di esso.
.wait:  LDC     42
        CMPC    43
        BEQ     .wait
.pronto:
        LDC     43
        TCB
        LDC     (56),BP
        STC     44
        LDC     43
        ADDC    #1
        CMPC    #RXSIZE
        BNE     .ok
        LDC     #0
.ok:    STC     43
        LDC     44
        RET

; ---- handler della tastiera
; AC va sullo stack e diventa il posto dove parcheggiare CH: un push invece
; di due. La lettura di CONDATA e' obbligatoria e viene per prima, perche' e'
; quella che toglie la richiesta: senza, l'interrupt si rialza subito.
; Le due condizioni stanno impacchettate nel byte 59, bit 0 is_input e bit 1
; is_run, e si provano con LSRC in ordine di frequenza: il bit 0 costa uno
; scorrimento, il bit 1 due. CH non ha AND, quindi questa e' la via piu' corta.
kbirq:  PHA
        TCA                         ; CH sopravvive in AC
        PHB
        LDC     >CONDATA            ; libera il registro e toglie la richiesta
        STC     58
        LDC     59
        LSRC                        ; is_input: qualcuno aspetta un carattere?
        BCC     .norun              ; no: si scarta, e si guarda solo il Ctrl-C
        LDC     58
        STC     45
        LDC     42
        TCB
        LDC     45
        STC     (56),BP
        LDC     42
        ADDC    #1
        CMPC    #RXSIZE
        BNE     .avanti
        LDC     #0
.avanti:
        STC     42                  ; fine della coda avanzata
        BRA     .exit
.norun: LSRC                        ; is_run: solo allora il Ctrl-C interrompe
        BCC     .exit
        LDC     58
        CMPC    #K_ETX
        BNE     .exit
        INCC    47
.exit:  PLB
        TAC
        PLA
        RTI

crlf:   LDC     #K_CR
        JSR     putc
        LDC     #K_LF
        JSR     putc
        RET

; ---- stampa la stringa a cui punta AC
; il puntatore sta in AC e sopravvive alla chiamata sullo stack: nessuna
; variabile in memoria, primo parametro in AC come vuole l'ABI di §12
puts:   TAB
        LDC     (BP)
        BCHZ    .done
        PHA
        JSR     putc
        PLA
        ADD     #1
        BRA     puts
.done:  RET

readline:
        LDA     #LINEBUF
        STA     38
.next:  JSR     getc
        CMPC    #K_CR
        BEQ     .end
        CMPC    #K_LF
        BEQ     .end
        LDB     38
        STC     (BP)
        JSR     putc
        LDA     38
        ADD     #1
        STA     38
        BRA     .next
.end:   LDB     38
        STZC    (BP)
        LDC     59
        ANDC    #2                  ; abbassa is_input, is_run resta
        STC     59
        JSR     crlf
        RET

; ============================================================
; cursore
; ============================================================
peekc:  LDC     (0),0
        RET

nextc:  LDC     (0),0               ; il carattere resta in CH
        INC     0                   ; il cursore avanza in memoria, AC intatto
        RET

skipsp: LDC     (0),0
        CMPC    #K_SP
        BNE     .done
        INC     0
        BRA     skipsp
.done:  RET

; ============================================================
; aritmetica senza segno: 32 op 30
; umul: 32 * 30 -> 32     udiv: 32 / 30 -> 32, resto 34
; ============================================================
; ---- umul8: AC * CH -> AC, moltiplicatore a 8 bit
; il prodotto si accumula in BP, che non ha bisogno di passare dalla memoria
; per essere sommato; LSRC estrae il bit del moltiplicatore nel carry e il
; loop esce appena CH e' esaurito, quindi le iterazioni sono al piu' 8
umul8:  LDB     #0
        BCHZ    .end
.loop:  LSRC
        BCC     .skip
        STA     8                   ; ADDB vuole l'operando in memoria
        ADDB    8
.skip:  ASL
        BCHNZ   .loop
.end:   TBA
        RET

; ---- umul: AC * M16[32] -> AC, prodotto troncato a 16 bit
; a*b = a*bl + (a*bh)*256, due moltiplicazioni a 8 bit: un moltiplicatore a
; 16 bit non si puo' scorrere, perche' nessuno scorrimento agisce in memoria
; e AC serve al moltiplicando
; NB: legge il byte 33, cioe' la meta' alta della word a 32. Non e' una
; collisione: e' il byte alto del moltiplicatore.
umul:   PHA                         ; a sopravvive alla chiamata sullo stack
        LDC     32                  ; bl
        JSR     umul8
        STA     6                   ; a*bl: due valori vivi, uno va in memoria
        PLA
        LDC     33                  ; bh
        JSR     umul8
        ASL
        ASL
        ASL
        ASL
        ASL
        ASL
        ASL
        ASL                         ; (a*bh) << 8
        ADD     6
        RET

udiv:   LDA     #0
        STA     34
        LDC     #16
        STC     36
.l:     LDA     32
        ASL
        STA     32
        LDA     34
        ROL
        STA     34
        BCS     .s
        CMP     30
        BCC     .k
.s:     SUB     30
        STA     34
        INC     32
.k:     DECC    36
        BNE     .l
        RET

; ---- con segno, il segno del risultato in (2),10
; ---- setsign: rende positivi 32 e 30, conta gli operandi negativi in (2),10
; il conteggio invece di un flag da invertire: non esiste EOR su CH, e
; l'alternativa era passare da AC solo per complementare un bit
setsign:
        LDC     #0
        STC     (2),10
        LDA     32
        BPL     .p1
        NEG
        STA     32
        INCC    (2),10
.p1:    LDA     30
        BPL     .p2
        NEG
        STA     30
        INCC    (2),10
.p2:    RET

; ---- fixsign: argomento in AC, risultato in AC
; il risultato e' negativo se gli operandi negativi erano in numero dispari
fixsign:
        LDC     (2),10
        LSRC                        ; bit 0 del conteggio nel carry
        BCC     .done
        NEG
.done:  RET

smul:   JSR     setsign             ; 32 = A, 30 = B, entrambi positivi
        LDA     30
        JSR     umul                ; B * M16[32], il prodotto e' commutativo
        JSR     fixsign
        STA     32
        RET

sdiv:   JSR     setsign
        JSR     udiv
        LDA     32
        JSR     fixsign
        STA     32
        RET

; ============================================================
; stampa di AC in decimale con segno
; ============================================================
; ---- putnum: stampa AC in decimale con segno
; ---- putnum: stampa AC in decimale, incolonnato a destra nel campo di
; larghezza (2),40. Il segno si conta nella larghezza, quindi le cifre si
; producono per prime e solo dopo si sa quanti spazi servono.
putnum: LDC     #0
        STC     (2),42              ; segno: 0 positivo
        ADD     #0                  ; N da AC, senza dipendere dal chiamante
        BPL     .pos
        NEG
        LDC     #1
        STC     (2),42
.pos:   STA     32
        LDA     #NUMBUF
        ADD     #8
        STA     38
        LDC     #0
        STC     (2),9
.digit: LDA     #10
        STA     30
        JSR     udiv                ; 32 /= 10, resto in 34
        LDC     34
        ADDC    #K_ZERO
        LDA     38
        SUB     #1
        STA     38
        LDB     38
        STC     (BP)
        LDC     (2),9
        ADDC    #1
        STC     (2),9
        LDA     32
        BNE     .digit
; spazi di riempimento: larghezza meno cifre meno l'eventuale segno
        LDC     (2),40
        TCA
        SUB     (2),9
        STA     (2),44
        LDC     (2),42
        BCHZ    .nosgn
        LDA     (2),44
        SUB     #1
        STA     (2),44
.nosgn: LDA     (2),44
        BMI     .nopad              ; numero piu' largo del campo
        BEQ     .nopad
.pad:   LDC     #K_SP
        JSR     putc
        LDA     (2),44
        SUB     #1
        STA     (2),44
        BNE     .pad
.nopad: LDC     (2),42
        BCHZ    .out
        LDC     #K_MINUS
        JSR     putc
.out:   LDB     38
        LDC     (BP)
        JSR     putc
        LDA     38
        ADD     #1
        STA     38
        DECC    (2),9
        BNE     .out
        RET

; ============================================================
; stack
; ============================================================
pushval:
        STA     28
        LDC     24
        TCB
        LDA     28
        STA     (12),BP
        LDC     24
        ADDC    #2
        STC     24
        RET

popval: LDC     24
        SUBC    #2
        STC     24
        TCB
        LDA     (12),BP
        RET

pushop: STC     45
        LDC     25
        TCB
        LDC     45
        STC     (14),BP
        LDC     25
        ADDC    #1
        STC     25
        RET

popop:  LDC     25
        SUBC    #1
        STC     25
        TCB
        LDC     (14),BP
        RET

peekop: LDC     25
        BCHZ    .empty
        SUBC    #1
        TCB
        LDC     (14),BP
        RET
.empty: LDC     #0
        RET

; ---- precedenza dell'operatore in CH
prec:   CMPC    #F_ABS
        BEQ     .three
        CMPC    #F_RND
        BEQ     .three
        CMPC    #F_AT
        BEQ     .three
        CMPC    #K_STAR
        BEQ     .two
        CMPC    #K_SLASH
        BEQ     .two
        CMPC    #K_PLUS
        BEQ     .one
        CMPC    #K_MINUS
        BEQ     .one
        LDC     #0
        RET
.one:   LDC     #1
        RET
.two:   LDC     #2
        RET
.three: LDC     #3
        RET

; ---- applica l'operatore in cima
; ---- applica l'operatore in cima allo stack
; l'operando A resta in AC per tutto il percorso: somma e sottrazione non lo
; scrivono mai in memoria, e solo moltiplicazione e divisione lo spillano in 32
; perche' i loro loop usano AC come registro di lavoro
apply:  JSR     popop
        STC     45
        CMPC    #F_ABS
        BEQ     .uabs
        CMPC    #F_RND
        BEQ     .urnd
        CMPC    #F_AT
        BEQ     .uat
        JSR     popval
        STA     30                  ; B in memoria: e' l'operando del flex
        JSR     popval              ; A resta in AC
        LDC     45
        CMPC    #K_PLUS
        BEQ     .add
        CMPC    #K_MINUS
        BEQ     .sub
        STA     32                  ; solo qui A deve passare dalla memoria
        CMPC    #K_STAR
        BEQ     .mul
        JSR     sdiv
        BRA     .push
.mul:   JSR     smul
        BRA     .push
.add:   ADD     30
        BRA     .push
.sub:   SUB     30
.push:  JSR     pushval
        RET

; ---- gli operatori unari: un solo operando
.uabs:  JSR     popval
        ADD     #0
        BPL     .push
        NEG
        BRA     .push
.urnd:  JSR     popval
        STA     30                  ; limite
        JSR     random
        STA     32                  ; tutti i 16 bit: udiv e' senza segno,
        JSR     udiv                ; e i bit bassi dell'LFSR sono poveri
        LDA     34
        ADD     #1                  ; 1..n
        BRA     .push
.uat:   JSR     popval
        AND     #0x7F               ; indice 0..127
        ASL
        ADD     54
        TAB
        LDA     (BP)
        BRA     .push

; ============================================================
; numero al cursore -> AC
; ============================================================
getnum: LDA     #0
        STA     28
.l:     JSR     peekc
        CMPC    #K_ZERO
        BCC     .done
        CMPC    #K_NINE
        BEQ     .ok
        BCS     .done
.ok:    JSR     nextc
        SUBC    #K_ZERO
        STC     46                  ; cifra
        LDA     28
        LDC     #10
        JSR     umul8               ; il moltiplicatore e' 10: basta la forma a 8 bit
        STA     28
        LDC     46
        TCA
        ADD     28
        STA     28
        BRA     .l
.done:  LDA     28
        RET

; ---- generatore pseudocasuale: LFSR a 16 bit, seme in 40-41
random: LDA     40
        ASL
        BCC     .no
        EOR     #0x2D               ; polinomio primitivo, byte basso
.no:    STA     40
        RET

; ---- variabile al cursore: BP = offset, AC = valore
varoff: JSR     nextc
        SUBC    #K_A
        ASLC
        TCB
        RET

varval: JSR     varoff
        LDA     (16),BP
        RET

; ============================================================
; valutazione dell'espressione al cursore -> AC
; ============================================================
eval:   LDC     #0
        STC     24
        STC     25
.operand:
        JSR     skipsp
        JSR     peekc
        CMPC    #K_MINUS
        BNE     .nomin
        LDA     #0
        JSR     pushval
        JSR     nextc
        LDC     #K_MINUS
        JSR     pushop
        BRA     .operand
.nomin: CMPC    #K_LPAR
        BNE     .nopar
        JSR     nextc
        LDC     #K_LPAR
        JSR     pushop
        BRA     .operand
.nopar: CMPC    #K_ZERO
        BCC     .isvar
        CMPC    #K_NINE
        BEQ     .isnum
        BCS     .isvar
.isnum: JSR     getnum
        JSR     pushval
        JMP     .operator
.isvar: JSR     peekc
        CMPC    #K_AT
        BEQ     .isarr
        LDA     #kwabs              ; ABS(x)
        STA     48
        JSR     match
        BCHNZ   .isabs
        LDA     #kwrnd              ; RND(x)
        STA     48
        JSR     match
        BCHNZ   .isrnd
        LDA     #kwsize             ; SIZE
        STA     48
        JSR     match
        BCHNZ   .issize
        JSR     varval
        JSR     pushval
        JMP     .operator
.isarr: INC     0                   ; consuma la chiocciola
        LDC     #F_AT
        JSR     pushop
        JMP     .operand
.isabs: LDC     #F_ABS
        JSR     pushop
        JMP     .operand
.isrnd: LDC     #F_RND
        JSR     pushop
        JMP     .operand
.issize:
        LDA     #TXTEND
        SUB     (2),6               ; byte liberi per il programma
        JSR     pushval
.operator:
        JSR     skipsp
        JSR     peekc
        CMPC    #K_RPAR
        BEQ     .rpar
        STC     37            ; operatore pendente: slot proprio, apply usa 45
        JSR     prec
        BCHZ    .final
        STC     (2),13            ; precedenza del nuovo operatore
.drain: JSR     peekop
        BCHZ    .shift
        JSR     prec
        CMPC    (2),13
        BCC     .shift
        JSR     apply
        BRA     .drain
.shift: JSR     nextc
        LDC     37
        JSR     pushop
        JMP     .operand
.rpar:  JSR     nextc
.rdrain:
        JSR     peekop
        CMPC    #K_LPAR
        BEQ     .rpop
        JSR     apply
        BRA     .rdrain
.rpop:  JSR     popop
        JMP     .operator
.final: LDC     25
        BCHZ    .value
        JSR     apply
        BRA     .final
.value: JSR     popval
        RET

; ============================================================
; confronto con una parola chiave: M16[48] = parola, avanza se combacia
; ritorna CH = 1 se combacia
; ============================================================
; BP e' l'indice e resta tale: ne' il confronto ne' l'avanzamento del cursore
; lo toccano. Il carattere atteso non passa da una variabile: si confronta
; direttamente con la memoria. peekc e nextc sono in linea, perche' una JSR
; piu' RET sono 16 cicli per un corpo di tre.
; Il primo carattere si prova PRIMA di salvare il cursore: il 45% delle
; chiamate fallisce, e per quelle salvataggio e ripristino sono venti cicli
; buttati.
match:  LDB     #0
        LDC     (0),0               ; carattere del sorgente
        CMPC    (48),BP             ; contro il primo atteso
        BNE     .no0                ; niente da ripristinare
        LDA     0
        STA     38                  ; ora conviene salvare
.l:     INC     0                   ; avanza
        ADDB    #1
        LDC     (48),BP             ; carattere atteso
        BCHZ    .yes                ; fine della parola: combacia
        LDC     (0),0
        CMPC    #K_DOT              ; un punto abbrevia: P. vale PRINT
        BEQ     .abbr
        CMPC    (48),BP
        BEQ     .l
        LDA     38
        STA     0                   ; ripristina: avevamo avanzato
.no0:   LDC     #0
        RET
.abbr:  INC     0                   ; consuma il punto
.yes:   LDC     #1
        RET

; ============================================================
; esegue l'istruzione al cursore
; 47 = 1 se e' avvenuto un salto, 2 se END; 50-51 = base della tabella
; ============================================================
execline:
        JSR     skipsp
        JSR     peekc
        BCHZ    .ret
; Una lettera seguita da '=' e' un'assegnazione nuda e non puo' essere una
; parola chiave: nessuna e' lunga un carattere. Senza questa scorciatoia
; ogni assegnazione percorre l'intera tabella prima di arrivare al ramo
; finale, ed e' l'istruzione piu' frequente dentro un loop.
        CMPC    #K_A
        BCC     .tab
        CMPC    #K_Z
        BEQ     .maybe
        BCS     .tab
.maybe: LDC     (0),1               ; il secondo carattere
        CMPC    #K_EQ
        BNE     .tab
        JSR     st_let
        JMP     .more
.tab:   LDA     #kwtab
        STA     50                  ; base della tabella di dispatch
        LDC     #0
        STC     52                  ; offset nella tabella
.try:   LDC     52
        TCB
        LDA     (50),BP             ; indirizzo della parola chiave
        BEQ     .bare               ; fine tabella: nessuna parola chiave
        STA     48
        JSR     match
        BCHNZ   .found
        LDC     52
        ADDC    #4
        STC     52
        BRA     .try
.found: LDC     52
        ADDC    #2
        TCB
        LDA     (50),BP             ; indirizzo dell'handler
        TAB
        JSR     BP                  ; con JSR si torna qui, non al chiamante
.more:  JSR     skipsp              ; piu' istruzioni per riga, separate da ';'
        JSR     peekc
        CMPC    #K_SEMI
        BNE     .ret
        LDC     (2),12
        BCHNZ   .ret                ; se c'e' stato un salto la riga finisce qui
        INC     0
        JMP     execline
.ret2:  RET
.bare:  JSR     peekc               ; assegnazione nuda: A = espressione
        CMPC    #K_AT
        BEQ     .doit               ; anche @(i) = espressione
        CMPC    #K_A
        BCC     .err
        CMPC    #K_Z
        BEQ     .doit
        BCS     .err
.doit:  JSR     st_let
        BRA     .more
.err:   JMP     what
.ret:   RET

what:   LDA     20                  ; se c'e' un record corrente, siamo in RUN
        BEQ     .diretto
        LDB     20
        LDA     (BP)
        JSR     putnum              ; il numero della riga colpevole
        LDC     #K_SP
        JSR     putc
.diretto:
        LDA     #msgwhat
        STA     38
        JSR     puts
        JSR     crlf
        RET

; ---- PRINT
st_print:
        JSR     skipsp
        JSR     peekc
        BCHZ    .eol
        CMPC    #K_HASH             ; #n imposta la larghezza di campo
        BNE     .noh
        INC     0
        JSR     eval
        STC     (2),40              ; solo il byte basso
        JMP     .sep
.noh:   CMPC    #K_QUOTE
        BNE     .expr
        JSR     nextc
.str:   JSR     nextc
        BCHZ    .eol
        CMPC    #K_QUOTE
        BEQ     .sep
        JSR     putc
        BRA     .str
.expr:  JSR     eval
        JSR     putnum
.sep:   JSR     skipsp
        JSR     peekc
        CMPC    #K_COMMA
        BNE     .eol
        JSR     nextc
        JSR     skipsp
        JSR     peekc
        BCHZ    .ret                ; virgola finale: niente ritorno a capo
        CMPC    #K_SEMI
        BEQ     .ret
        JMP     st_print
.eol:   JSR     crlf
.ret:
        RET

; ---- LET, con o senza la parola chiave
st_let: JSR     skipsp
        JSR     peekc
        CMPC    #K_AT
        BNE     .var
        INC     0                   ; la chiocciola
        JSR     eval                ; l'indice: eval gestisce le parentesi e
        AND     #0x7F               ; si ferma sull'uguale, che ha precedenza 0
        ASL
        ADD     54
        PHA                         ; l'indirizzo dell'elemento sopravvive
        JSR     skipsp              ; sullo stack: e' un salva-e-ripristina,
        JSR     nextc               ; non una variabile su cui si opera
        CMPC    #K_EQ
        BNE     .err2
        JSR     eval
        PLB                         ; ripreso direttamente in BP
        STA     (BP)
        RET
.err2:  PLA                         ; lo stack va riequilibrato prima di uscire
        JMP     what
.err:   JMP     what
.var:   JSR     varoff
        STB     52                  ; offset della variabile
        JSR     skipsp
        JSR     nextc
        CMPC    #K_EQ               ; senza '=' non e' un'assegnazione
        BEQ     .ok
        JMP     what                ; oltre la portata di un branch
.ok:
        JSR     eval
        STA     (2),14
        LDB     52
        LDA     (2),14
        STA     (16),BP
        RET

; ---- IF expr rel expr THEN istruzione
st_if:  JSR     eval
        STA     (2),14                  ; primo operando
        JSR     skipsp
        JSR     nextc
        STC     (2),11                  ; primo carattere della relazione
; il secondo carattere della relazione: '=' fa la forma <= o >=, e un '>'
; dopo un '<' fa <>. Il codice risultante e' il primo carattere, piu' 128
; per la forma con '=', oppure 1 per <>
        JSR     peekc
        CMPC    #K_EQ
        BNE     .nq
        JSR     nextc
        LDC     (2),11
        ADDC    #128
        STC     (2),11
        BRA     .one
.nq:    CMPC    #K_GT               ; puo' essere <>
        BNE     .one
        LDC     (2),11
        CMPC    #K_LT               ; solo dopo un '<'
        BNE     .one
        JSR     nextc
        LDC     #1
        STC     (2),11
.one:   JSR     eval
        STA     (2),16
        LDC     (2),11
        CMPC    #1
        BEQ     .ne
        CMPC    #K_EQ
        BEQ     .eq
        CMPC    #K_LT
        BEQ     .lt
        CMPC    #K_GT
        BEQ     .gt
        CMPC    #188                ; '<' + 128 = <=
        BEQ     .le
        BRA     .ge                 ; '>' + 128 = >=
.eq:    LDA     (2),14
        CMP     (2),16
        BEQ     .true
        BRA     .false
.ne:    LDA     (2),14
        CMP     (2),16
        BNE     .true
        BRA     .false
.lt:    LDA     (2),14
        CMP     (2),16
        BLT     .true
        BRA     .false
.gt:    LDA     (2),16
        CMP     (2),14
        BLT     .true
        BRA     .false
.le:    LDA     (2),16
        CMP     (2),14
        BGE     .true
        BRA     .false
.ge:    LDA     (2),14
        CMP     (2),16
        BGE     .true
        BRA     .false
.true:  LDA     #kwthen
        STA     48
        JSR     skipsp
        JSR     match               ; THEN e' opzionale
        JSR     execline
        RET
.false: RET

; ============================================================
; FOR ... TO ... STEP / NEXT
; Entrata dello stack, 10 byte:
;   0    offset della variabile      1-2  limite
;   3-4  passo                       5-6  record di programma
;   7-8  cursore nella riga          9    non usato
; 22-23 = prima entrata libera, 26-27 = entrata in esame
; ============================================================
st_for: JSR     skipsp
        JSR     varoff
        STB     (2),24              ; offset della variabile di controllo
        JSR     skipsp
        JSR     nextc
        CMPC    #K_EQ
        BNE     .err
        JSR     eval                ; valore iniziale
        LDB     (2),24
        STA     (16),BP             ; assegna alla variabile
        LDA     #kwto
        STA     48
        JSR     skipsp
        JSR     match
        BCHZ    .err
        JSR     eval                ; limite
        STA     (2),26
        LDA     #1
        STA     (2),28              ; passo implicito
        LDA     #kwstep
        STA     48
        JSR     skipsp
        JSR     match
        BCHZ    .push
        JSR     eval
        STA     (2),28
.push:  LDA     22
        CMP     (2),32
        BCS     .err                ; stack dei FOR pieno
        STA     26                  ; entrata corrente = prima libera
        LDC     (2),24
        LDB     #0
        STC     (26),BP             ; offset variabile
        LDB     #1
        LDA     (2),26
        STA     (26),BP             ; limite
        LDB     #3
        LDA     (2),28
        STA     (26),BP             ; passo
        LDA     20
        PHA
        JSR     nextrec             ; il record DOPO il FOR: tornare al FOR
        LDA     20                  ; rieseguirebbe l'inizializzazione
        STA     (2),36
        PLA
        STA     20                  ; ripristina il record corrente
        LDB     #5
        LDA     (2),36
        STA     (26),BP
        LDA     22
        ADD     #8
        STA     22
        RET
.err:   JMP     what

st_next:
        JSR     skipsp
        JSR     varoff
        STB     (2),24              ; variabile richiesta
        LDA     22
.find:  CMP     (2),30
        BEQ     .noloop             ; stack vuoto: NEXT senza FOR
        SUB     #8
        STA     26
        LDB     #0
        LDC     (26),BP
        STC     (2),34
        LDC     (2),24
        CMPC    (2),34
        BEQ     .found
        LDA     26                  ; non e' questa: scarta e continua
        BRA     .find
.found: LDA     26
        ADD     #8
        STA     22                  ; scarta le entrate piu' interne
        LDB     #0
        LDC     (26),BP
        TCB
        LDA     (16),BP             ; valore corrente
        STB     (2),24
        LDB     #3
        ADD     (26),BP             ; piu' il passo
        STA     (2),26              ; nuovo valore
        LDB     (2),24
        STA     (16),BP             ; scrivilo nella variabile
        LDB     #3
        LDA     (26),BP
        BPL     .su
; passo negativo: si continua finche' valore >= limite
        LDB     #1
        LDA     (2),26
        CMP     (26),BP
        BGE     .loop
        BRA     .fine
.su:    LDB     #1
        LDA     (26),BP
        CMP     (2),26              ; limite - valore
        BGE     .loop
.fine:  LDA     26
        STA     22                  ; loop concluso: togli l'entrata
        RET
.loop:  LDB     #5
        LDA     (26),BP
        STA     20                  ; torna al record del FOR
        LDB     #7
        LDA     (26),BP
        STA     0                   ; e al cursore subito dopo il FOR
        LDC     #1
        STC     (2),12              ; segnala salto: RUN non avanza
        RET
.noloop:
        LDA     #msgfor
        JSR     puts
        JSR     crlf
        LDC     #2
        STC     (2),12
        RET

; ---- INPUT: legge un numero da console in una o piu' variabili
st_input:
        JSR     skipsp
        JSR     peekc
        CMPC    #K_QUOTE            ; richiesta scritta dal programma
        BNE     .std
        INC     0
        LDC     59
        ORC     #1
        STC     59
.pr:    JSR     nextc
        BCHZ    .var
        CMPC    #K_QUOTE
        BEQ     .var
        JSR     putc
        BRA     .pr
.std:   LDC     59
        ORC     #1                  ; anche qui, prima della richiesta
        STC     59
        LDC     #K_QUERY
        JSR     putc
.var:   LDC     #K_SP
        JSR     putc
        JSR     skipsp
        JSR     varoff
        STB     (2),24
        LDA     0
        PHA                         ; il cursore del programma
        JSR     readline
        LDA     #LINEBUF
        STA     0
        JSR     skipsp
        JSR     eval                ; accetta anche un'espressione
        LDB     (2),24
        STA     (16),BP
        PLA
        STA     0                   ; ripristina il cursore
        JSR     skipsp
        JSR     peekc
        CMPC    #K_COMMA
        BNE     .done
        JSR     nextc
        JMP     st_input
.done:  RET

; ---- REM: il resto della riga e' commento
st_rem: LDC     (0),0
        BCHZ    .done
        INC     0
        BRA     st_rem
.done:  RET

; ---- NEW: azzera il programma
st_new: LDA     #TXTBASE
        STA     (2),6
        LDB     (2),6
        STZ     (BP)
        LDA     #FORSTK
        STA     22
        LDC     #0
        STC     (2),8
        RET

; ---- GOTO
st_goto:
        JSR     eval
        STA     (2),18
        JSR     findline
        BCHZ    .nol
        LDC     #1
        STC     (2),12
        RET
.nol:   LDA     #msgline
        STA     38
        JSR     puts
        JSR     crlf
        LDC     #2
        STC     (2),12
        RET

; ---- GOSUB: salva il record corrente sullo stack in RAM
st_gosub:
        JSR     eval
        STA     (2),18
        LDC     (2),8
        TCB
        LDA     20
        STA     (18),BP
        LDC     (2),8
        ADDC    #2
        STC     (2),8
        JSR     findline
        BCHZ    .nol
        LDC     #1
        STC     (2),12
        RET
.nol:   LDA     #msgline
        STA     38
        JSR     puts
        JSR     crlf
        LDC     #2
        STC     (2),12
        RET

; ---- RETURN
st_return:
        LDC     (2),8
        BCHZ    .err
        SUBC    #2
        STC     (2),8
        TCB
        LDA     (18),BP
        STA     20
        JSR     nextrec             ; riprende dopo la riga del GOSUB
        LDC     #1
        STC     (2),12
        RET
.err:   LDA     #msgret
        STA     38
        JSR     puts
        JSR     crlf
        LDC     #2
        STC     (2),12
        RET

st_end: LDC     #2
        STC     (2),12
        RET

; ---- RUN
st_run: LDC     59
        ORC     #2                  ; is_run
        STC     59
        LDA     #TXTBASE
        STA     20
        LDC     #0
        STC     (2),8
.step:  LDC     47
        BCHNZ   .rotto              ; Ctrl-C durante l'esecuzione
        LDB     20
        LDA     (BP)                ; numero di riga
        BEQ     .done
        LDA     20
        ADD     #2
        STA     0                   ; cursore sul testo della riga
        LDC     #0
        STC     (2),12
        JSR     execline
        LDC     (2),12
        CMPC    #2
        BEQ     .done
        CMPC    #1
        BEQ     .step               ; salto avvenuto: 20-21 punta gia' alla nuova
        JSR     nextrec
        BRA     .step
.done:  LDC     59
        ANDC    #1
        STC     59
        RET
.rotto: LDC     59
        ANDC    #1
        STC     59
        STC     47
        LDA     #msgstop
        STA     38
        JSR     puts
        LDB     20
        LDA     (BP)
        JSR     putnum              ; la riga dove si e' fermato
        JSR     crlf
        RET

; ---- LIST
st_list:
        LDA     #TXTBASE
        STA     20
.step:  LDB     20
        LDA     (BP)
        BEQ     .done
        JSR     putnum
        LDC     #K_SP
        JSR     putc
        LDA     20
        ADD     #2
        JSR     puts
        LDA     #VARS
        STA     16                  ; ripristina la base delle variabili
        JSR     crlf
        JSR     nextrec
        BRA     .step
.done:  RET

; ============================================================
; gestione del testo del programma
; record: [num16][testo...][0], chiuso da num16 = 0
; ============================================================

; ---- avanza 20 al record successivo
nextrec:
        INC     20                  ; salta i due byte del numero di riga
        INC     20
.l:     LDB     20
        LDC     (BP)                ; byte del testo
        INC     20
        BCHNZ   .l                  ; avanza fino allo zero, compreso
        RET

; ---- cerca la riga il cui numero e' in (2),18; 20-21 = record, CH = 1 se trovata
findline:
        LDA     #TXTBASE
        STA     20
.l:     LDB     20
        LDA     (BP)
        BEQ     .no
        CMP     (2),18
        BEQ     .yes
        JSR     nextrec
        BRA     .l
.yes:   LDC     #1
        RET
.no:    LDC     #0
        RET

; ---- inserisce o sostituisce la riga in LINEBUF
storeline:
        JSR     getnum
        STA     (2),18                  ; numero di riga
        JSR     skipsp
        LDA     0
        STA     (2),20                  ; inizio del testo nella riga letta
        JSR     findline
        BCHZ    .ins
        JSR     delrec              ; esiste: cancellala e reinserisci
.ins:   LDB     (2),20
        LDC     (BP)
        BCHZ    .ret                ; nessun testo: era una cancellazione
        JSR     findslot            ; 20-21 = punto di inserimento
        JSR     txtlen              ; (2),22 = lunghezza del record da inserire
        JSR     makeroom
        LDB     20
        LDA     (2),18
        STA     (BP)                ; numero di riga
        LDA     20
        ADD     #2
        STA     (2),0
        LDA     (2),20
        STA     (2),2
.cp:    LDB     (2),2
        LDC     (BP)
        STC     45
        LDB     (2),0
        LDC     45
        STC     (BP)
        LDC     45
        BCHZ    .ret
        LDA     (2),0
        ADD     #1
        STA     (2),0
        LDA     (2),2
        ADD     #1
        STA     (2),2
        BRA     .cp
.ret:   RET

; ---- lunghezza del testo a M16[(2),20], zero compreso, in (2),22
txtlen: LDA     #2                  ; i due byte del numero di riga
        STA     (2),22
        LDA     (2),20
        STA     (2),0
.l:     LDB     (2),0
        LDC     (BP)
        INC     (2),22
        INC     (2),0
        BCHNZ   .l                  ; conta anche lo zero terminatore
        RET

; ---- primo record con numero maggiore di (2),18; 20-21 = quel record
findslot:
        LDA     #TXTBASE
        STA     20
.l:     LDB     20
        LDA     (BP)
        BEQ     .done
        CMP     (2),18
        BCS     .done               ; numero corrente >= cercato
        JSR     nextrec
        BRA     .l
.done:  RET

; ---- apre (2),22 byte a partire da 20-21, spostando la coda verso l'alto
makeroom:
        LDA     (2),6
        STA     (2),0                  ; sorgente: fine del testo
        LDA     (2),6
        ADD     (2),22
        STA     (2),2                  ; destinazione
        LDA     (2),2
        STA     (2),6                  ; nuova fine
.l:     LDB     (2),0
        LDC     (BP)
        STC     45
        LDB     (2),2
        LDC     45
        STC     (BP)
        LDA     (2),0
        CMP     20
        BEQ     .done
        LDA     (2),0
        SUB     #1
        STA     (2),0
        LDA     (2),2
        SUB     #1
        STA     (2),2
        BRA     .l
.done:  RET

; ---- cancella il record a 20-21, compattando la coda
delrec: LDA     20
        STA     (2),0                  ; destinazione
        LDA     20
        PHA                         ; 20-21 va ripristinato in uscita
        JSR     reclen              ; (2),22 = lunghezza del record a 20-21
        LDA     20
        ADD     (2),22
        STA     (2),2                  ; sorgente
.l:     LDB     (2),2
        LDC     (BP)
        STC     45
        LDB     (2),0
        LDC     45
        STC     (BP)
        LDA     (2),2
        CMP     (2),6
        BEQ     .done
        LDA     (2),2
        ADD     #1
        STA     (2),2
        LDA     (2),0
        ADD     #1
        STA     (2),0
        BRA     .l
.done:  LDA     (2),6
        SUB     (2),22
        STA     (2),6
        PLA
        STA     20
        RET

; ---- lunghezza del record a 20-21 -> (2),22
reclen: LDA     20
        ADD     #2
        STA     (2),0
        LDA     #2                  ; i due byte del numero di riga
        STA     (2),22
.l:     LDB     (2),0
        LDC     (BP)
        INC     (2),22
        INC     (2),0
        BCHNZ   .l                  ; conta anche lo zero terminatore
        RET

; ============================================================
; testi
; ============================================================
kwprint:  .db "PRINT", 0
kwlet:    .db "LET", 0
kwif:     .db "IF", 0
kwthen:   .db "THEN", 0
kwgoto:   .db "GOTO", 0
kwgosub:  .db "GOSUB", 0
kwreturn: .db "RETURN", 0
kwend:    .db "END", 0
kwrun:    .db "RUN", 0
kwlist:   .db "LIST", 0
kwabs:    .db "ABS", 0
kwrnd:    .db "RND", 0
kwsize:   .db "SIZE", 0
kwfor:    .db "FOR", 0
kwto:     .db "TO", 0
kwstep:   .db "STEP", 0
kwnext:   .db "NEXT", 0
kwinput:  .db "INPUT", 0
kwrem:    .db "REM", 0
kwnew:    .db "NEW", 0
kwstop:   .db "STOP", 0
; ordinata per frequenza di esecuzione, non per gusto: il dispatch e' una
; scansione lineare, e ogni voce che precede costa un confronto di stringa.
; Mettere IF e GOTO in nona e decima posizione costava il 25% del tempo.
kwtab:    .dw kwif,     st_if
          .dw kwgoto,   st_goto
          .dw kwprint,  st_print
          .dw kwnext,   st_next
          .dw kwlet,    st_let
          .dw kwfor,    st_for
          .dw kwgosub,  st_gosub
          .dw kwreturn, st_return
          .dw kwinput,  st_input
          .dw kwrem,    st_rem
          .dw kwend,    st_end
          .dw kwstop,   st_end
          .dw kwrun,    st_run
          .dw kwlist,   st_list
          .dw kwnew,    st_new
          .dw 0, 0

msgwhat:  .db "WHAT?", 0
msgline:  .db "NO LINE", 0
msgret:   .db "NO GOSUB", 0
msgfor:   .db "NO FOR", 0
msgstop:  .db "STOP AT", 0

        .advance 0xFFF8
        .dw reset, reset, kbirq, reset
