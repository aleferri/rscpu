# Tiny BASIC su RSCPU

Riferimento: `rscpu-isa.md` revisione 1.0. Sorgente in `rscpu-toolchain/tinybasic/tb.s`, regressione
in `tb_test.py`, programma di esempio in `primi.bas`.

L'interprete assembla, gira nel simulatore e passa **41 prove, 13 verifiche di relazione e 25 programmi completi**. Tutti i numeri qui sono
misurati: le dimensioni dagli indirizzi delle etichette prodotti dall'assemblatore, i cicli
dall'esecuzione.

## 1. Cosa c'è

Sottoinsieme di Palo Alto Tiny BASIC (Li-Chen Wang, *Dr. Dobb's Journal*, maggio 1976).

| | |
|---|---|
| Istruzioni | `PRINT`, `LET`, assegnazione nuda, `IF`/`THEN`, `GOTO`, `GOSUB`, `RETURN`, `FOR`/`TO`/`STEP`, `NEXT`, `INPUT`, `REM`, `NEW`, `END`, `STOP`, `RUN`, `LIST` |
| Più istruzioni per riga | separate da `;`, come nell'originale |
| Funzioni | `ABS(x)`, `RND(n)`, `SIZE` |
| Array | `@(i)`, 128 word, come valore e come destinazione |
| Espressioni | `+ - * /`, parentesi annidate senza limite, meno unario, precedenza |
| Relazioni | `=`, `<>`, `<`, `>`, `<=`, `>=` |
| Variabili | `A`–`Z`, interi a 16 bit con segno |
| Editing | inserimento, sostituzione e cancellazione di riga per numero |
| Diagnostica | `WHAT?`, `NO LINE`, `NO GOSUB` |

### Cosa manca ancora rispetto all'originale

| | |
|---|---|
| `#` per la larghezza di campo in `PRINT` | non implementato: `PRINT #5,42` non fa quello che dovrebbe |
| spaziatura fra gli elementi di `PRINT` | l'originale incolonna, qui `PRINT 1,2` stampa `12` |
| `INPUT` con stringa di richiesta | la stringa viene ignorata, il prompt è sempre `?` |
| interruzione da tastiera durante `RUN` | assente: un loop infinito non si ferma |
| controllo di limite sull'indice di `@()` | l'indice è mascherato a 0..127 senza segnalare l'errore |
| `@()` condiviso col testo del programma | nell'originale l'array cresce verso il basso dalla cima della RAM e `SIZE` ne tiene conto; qui è un'area fissa di 128 word |
| messaggi d'errore distinti | l'originale ne ha diversi, qui sono tre |

Le prime tre sono lavoro di codice senza meccanismi nuovi. L'interruzione da tastiera richiede di
leggere lo stato della console dentro il loop di `RUN`, cioè sei byte. Le ultime due sono scelte di
progetto diverse, non omissioni.

Le tre funzioni non sono routine chiamate ma **operatori unari a precedenza 3** sullo stack degli
operatori, e questa è la parte non ovvia. La prima versione le aveva scritte come routine che
chiamavano `eval` per l'argomento fra parentesi, e non funzionava: `eval` azzera gli indici degli
stack, quindi la chiamata annidata cancellava lo stato del chiamante. La soluzione non era rendere
`eval` rientrante, era accorgersi che **`eval` già gestisce le parentesi** col marcatore sullo stack.
Un marcatore in più e tre rami in `apply` bastano, e `PRINT 1+ABS(0-2)` funziona senza ricorsione.

`FOR` tiene uno stack proprio in RAM a `0x2500`, quattro livelli da 8 byte: offset della variabile,
limite, passo, e **il record da cui riparte `NEXT`** — che è quello *dopo* il `FOR`, perché tornare al
`FOR` stesso rieseguirebbe l'inizializzazione. Il cursore non serve, perché `RUN` lo ricalcola sempre
dall'inizio del record. `NEXT V` cerca dall'alto l'entrata con quella variabile e scarta le più
interne, come fa l'originale.

## 2. Dimensioni

**2615 byte** di codice:

| Parte | Byte |
|---|---|
| istruzioni e dispatch | 909 |
| stack, valutatore e `match` | 528 |
| gestione del testo del programma | 274 |
| aritmetica, funzioni, stampa decimale | 221 |
| console, cursore, lettura di riga | 94 |

Il Tiny BASIC originale sta in circa 2 KB su 8080. Le due cifre non sono confrontabili direttamente,
perché questo ha meno istruzioni, ma dicono che l'ordine di grandezza è quello atteso. Il fattore che
più ha inciso è l'operando implicito `(BP)`: la scansione di testo e la copia di record, che sono
metà del programma, usano istruzioni da un byte dove il modo indicizzato ne vorrebbe due.

## 3. Velocità

| | Cicli macchina |
|---|---|
| `PRINT 1+2*3` dall'invio alla risposta | 6.520 |
| `PRINT 2*(3+4*(5-1))`, cinque operatori | 14.703 |
| una iterazione di `A=A+1` più `IF A<100 THEN GOTO` | 11.239 |
| i primi fino a 40, programma completo | 1.419.708 |

A 2 MHz un'iterazione di loop BASIC è circa 5,6 ms, e i primi fino a 40 richiedono sette decimi di
secondo. È lento perché **ogni riga viene ri-tokenizzata a ogni passaggio**: il Tiny BASIC originale
fa lo stesso, e la memoria del programma è testo, non token. Tokenizzare in fase di inserimento
sarebbe il primo intervento se servisse velocità.

## 4. La moltiplicazione, che è il pezzo meno ovvio

Un moltiplicatore a 16 bit **non si può scorrere**: nessuno scorrimento agisce sulla memoria, e `AC`
serve al moltiplicando. Quindi la moltiplicazione primitiva è **16 × 8**, con il moltiplicatore in
`CH` scorso da `LSRC` e il prodotto accumulato in `BP`, che non ha bisogno di passare dalla memoria:

```asm
umul8:  LDB   #0                ; AC * CH -> AC
        BCHZ  .end
.loop:  LSRC                    ; bit del moltiplicatore nel carry
        BCC   .skip
        STA   8                 ; ADDB vuole l'operando in memoria
        ADDB  8
.skip:  ASL
        BCHNZ .loop             ; esce appena CH e' esaurito
.end:   TBA
        RET
```

Diciassette byte, e **le iterazioni sono al più otto invece di sedici fisse**: il loop esce quando il
moltiplicatore è consumato. È questo, non la lunghezza del codice, il guadagno grosso — sul programma
dei primi vale il 21% di cicli.

Il prodotto a 16 × 16 si compone da due 16 × 8, perché `a·b = a·bl + (a·bh)·256`, e il risultato è
esatto modulo 2¹⁶: `300*300` dà 24464 e `1000*1000` dà 16960, verificati. **Troncare il
moltiplicatore a 8 bit invece di comporre non funziona**: `256*256` darebbe zero in entrambi i casi,
ma `300*300` darebbe 13200 invece di 24464, e `3*1000` darebbe 696 invece di 3000.

Il segno si tratta a parte, con un conteggio invece di un flag da invertire: `setsign` incrementa un
contatore per ogni operando negativo e `fixsign` guarda il bit 0 con `LSRC`, quindi il risultato è
negativo se i negativi erano in numero dispari.

Quando l'ho scritto `CH` non aveva operazioni logiche e il conteggio era l'unica via. Ora `EORC`
esiste e `LDC / EORC #1 / STC` invertirebbe il flag direttamente — ma il conteggio costa uguale e
non l'ho cambiato: è una di quelle riscritture che si fanno solo se si tocca la routine per altro.

## 5. Le tre decisioni di architettura

**Il valutatore non è ricorsivo.** Lo stack contiene solo indirizzi di ritorno e la scratchpad non ha
indirizzamento relativo a un frame, quindi la ricorsione non è disponibile (§12.1 della spec). Le
espressioni si valutano con l'algoritmo a due stack in RAM — uno di valori a 16 bit, uno di operatori
a byte, entrambi con l'indice in scratchpad. Un solo livello di chiamata, nessun limite di
annidamento: `2*(3+4*(5-1))` funziona, e funzionerebbe con dieci parentesi.

**`GOSUB` usa uno stack proprio in RAM**, non quello hardware. La sua profondità dipende dal programma
dell'utente e non dal codice dell'interprete, quindi non può consumare un budget fisso.

**Le variabili fredde stanno dietro un puntatore.** La scratchpad è 64 byte e le variabili
dell'interprete sono 60. Ventitré byte di quelle usate raramente — temporanei di copia, operandi di
`IF`, numero di riga cercato — stanno in un blocco a `0x0060` raggiunto con `(2),n`, che costa gli
stessi 2 byte di istruzione della forma diretta e tre cicli in più. Occupazione risultante: **44 byte su 64**, e il blocco freddo è cresciuto a 38 byte con l'arrivo di
`FOR`.

Riportare indietro il blocco freddo non conviene: costa **14.715 cicli su 1.392.702, l'1,06%**, e
prenderebbe 24 dei byte liberi. Il margine serve alle istruzioni nuove più di quell'1%.

## 6. Stato, argomenti, locali

Le 60 variabili si dividono in tre categorie con vite diverse. La classificazione è ricavata dal
grafo delle chiamate: una variabile è locale se le routine che la toccano non possono essere attive
contemporaneamente.

### Stato persistente: 17 byte

| | Byte | Contenuto | Vive |
|---|---|---|---|
| `0-1` | 2 | cursore sul testo, base del modo `10` | una riga |
| `2-3` | 2 | puntatore al blocco freddo | sempre |
| `12-19` | 8 | basi dei due stack, delle variabili, dello stack `GOSUB` | sempre |
| `20-21` | 2 | record di programma in esecuzione | un `RUN` |
| `C6` | 2 | fine del testo del programma | sempre |
| `C8` | 1 | indice dello stack `GOSUB` | un `RUN` |

**Diciassette byte sono tutto lo stato che questo interprete ha**, e dieci di quelli sono costanti
scritte una volta all'avvio. È poco, e spiega perché un BASIC ci sta: il resto è transiente.

### Argomenti e valori di ritorno: 18 byte

Il canale fra chiamante e chiamato, vivo per la durata di una chiamata: il numero di riga verso
`findline`, la lunghezza del record verso `makeroom`, gli operandi verso moltiplicazione e divisione,
la parola chiave verso `match`, l'offset che `varoff` produce.

Esistono perché **questa macchina ha tre registri**: qualunque routine con più di due parametri passa
dalla memoria. È il conto dei registri, non una scelta di stile. Dove il parametro è uno solo, l'ABI
di §12 lo vuole in `AC` e ci sta — `puts` prende il puntatore in `AC` e lo conserva sullo stack
attraverso la chiamata a `putc`.

### Locali: 23 byte

I temporanei che muoiono al ritorno. Nove sono condivisi fra routine che il grafo dimostra non
possano coesistere — i puntatori di copia fra `storeline`, `makeroom` e `delrec`, il segno fra
`setsign` e `fixsign`, il contatore fra `umul` e `udiv`.

Con un overlay progettato invece che scoperto a posteriori si recupererebbero 8-10 byte. Non l'ho
fatto: il guadagno è modesto e il rischio è quello descritto in §6, cioè una condivisione sbagliata
che non dà errore di compilazione.

### Le sette variabili single-use, e perché restano

Toccate da una sola routine e non usate come base di un modo indicizzato:

| | Routine | Usi | Perché non si elimina |
|---|---|---|---|
| `C9` | `putnum` | 4 | contatore di cifre, vive attraverso le chiamate a `putc` |
| `C11` | `st_if` | 6 | il carattere della relazione, vive attraverso due `eval` |
| `C13` | `eval` | 2 | precedenza dell'operatore, vive attraverso `prec` e `peekop` |
| `C16` | `st_if` | 7 | secondo operando del confronto, vive attraverso il dispatch |
| `S6` | `umul` | 2 | due valori vivi insieme, uno deve stare in memoria |
| `S8` | `umul8` | 2 | `ADDB` vuole l'operando in memoria |
| `S33` | `umul` | 1 | **non è una variabile**: è la metà alta della word a 32 |

Le prime quattro sopravvivono a una chiamata che distrugge i registri, quindi la memoria è
obbligatoria: `PHA`/`PLA` non aiutano perché il valore è a 8 bit e andrebbe zero-esteso in `AC`
all'andata e ristretto al ritorno.

Due che c'erano prima sono state eliminate, ed erano esattamente il caso per cui `PHA` e `PLA`
esistono — un salvataggio attraverso una chiamata: `umul` ora spinge il moltiplicando sullo stack
invece di parcheggiarlo, e `delrec` fa lo stesso col puntatore al record.

**`S8` è la più interessante, perché non è eliminabile in linea di principio.** Il prodotto si
accumula in `BP`, e `ADDB` vuole l'operando in memoria: non esiste una somma registro-registro. E non
è una dimenticanza dell'ISA, è il datapath (§8): i due bus operando sono **asimmetrici**, il bus `A`
lo pilotano i registri e il bus `B` la memoria, quindi nessuna operazione può avere due registri come
operandi. Accumulare in un registro costa una `STA` per addizione, e vale per tutta l'ISA.

### `PHC`/`PLC`: 0,64%, e non valgono due opcode

Salvare `CH` attraverso una chiamata costa oggi `STC d` più `LDC d`, quattro byte e sette cicli, più
uno slot. Con un push e un pop dedicati sarebbero due byte e quattro cicli, e lo slot si libera.

Nell'interprete i punti che ne beneficerebbero sono **due**: la cifra in `getnum`, salvata attraverso
`umul8`, e l'operatore in attesa in `eval`, salvato attraverso il ciclo di drenaggio. Insieme si
eseguono **2.330 volte** sul programma dei primi, cioè **6.990 cicli su 1.094.964: lo 0,64%**.

E nell'unico posto dove sembrerebbero naturali — l'handler di interrupt — non servono: il trucco di
parcheggiare `CH` in `AC` con `TCA`, avendo già spinto `AC`, usa **uno slot in meno** di quanto farebbe
un `PHC`, a parità di istruzioni.

Vale la pena confrontarlo con le altre aggiunte per capire il criterio: `(BP)` valeva il 5,2%,
l'uscita anticipata da `match` il 7,3%, la scorciatoia per le assegnazioni il 10,5%, le logiche su `CH`
hanno chiuso un buco strutturale che bloccava tre volte lo stesso lavoro. `PHC`/`PLC` non fanno né
l'una né l'altra cosa: sono comodità.

### Il costo di variabili `A1`–`Z9`

Oggi le variabili sono 26, l'offset è `(lettera - 'A') * 2` e si calcola con un solo `ASLC`: **3
cicli**. Estenderle a `A1`–`Z9` ha due codifiche possibili e nessuna delle due è gratis.

| | Variabili | RAM | `varoff` |
|---|---|---|---|
| oggi | 26 | 52 byte | 3 cicli |
| indice compatto, `(l-A)*10 + c` | 260 | 520 byte | ~30 cicli, ~22 byte di codice |
| indice sparso, `(l-A)*16 + c` | 416 slot usabili 260 | 832 byte, 312 sprecati | ~18 cicli, ~12 byte |

Il compatto paga in cicli perché il `*10` va composto da scorrimenti e somme; lo sparso paga in RAM
ma tiene l'indirizzo a soli scorrimenti. La RAM c'è — `0x0080`–`0x7FFF` è quasi tutta libera — quindi
la scelta sensata è **lo sparso**.

Il costo vero però non è nessuno dei due: è che `varoff` sta nel percorso caldo. Ogni operando di
ogni espressione ci passa, e moltiplicare per sei il suo costo si sente. Un compromesso che
costerebbe quasi niente è **rendere la cifra facoltativa e pagarla solo chi la usa**: se il carattere
dopo la lettera non è una cifra si prende la via di oggi a 3 cicli, altrimenti quella lunga. Due
istruzioni di controllo sul percorso caldo, e `A`–`Z` restano veloci come adesso.

### Cosa può stare sullo stack, e cosa no

Con 32 slot e i push che non escono sul bus viene naturale chiedersi se le locali possano vivere lì
invece che in scratchpad. La risposta si divide nettamente in due.

**Un valore salvato attraverso una chiamata: sì, ed è il caso per cui `PHA`/`PLA` esistono.** Tre
variabili sono già state convertite così — il moltiplicando in `umul`, il puntatore al record in
`delrec`, e l'indirizzo dell'elemento in `st_let`, che si spinge come `AC` e si riprende
direttamente in `BP` con `PLB`. Ogni conversione libera due byte di scratchpad e toglie una
variabile dall'inventario.

**Un valore su cui si opera: no, e non è una questione di capienza.** Non esiste un modo di
indirizzamento relativo a `SP`: `PHA` e `PLA` danno accesso LIFO alla sola cima. L'operando A di
`apply` finisce in memoria non perché manchi spazio, ma perché `umul` lo legge **come operando
indirizzabile** — la moltiplicazione compone due 16×8 leggendo il byte basso e quello alto della
stessa word. Sullo stack quei due byte non sono raggiungibili.

E per i byte la convenienza si inverte comunque: `PHA` spinge 16 bit, quindi salvare `CH` costa
`TCA`/`PHA` all'andata e `PLA`/`TAC` al ritorno, quattro istruzioni contro le due di uno slot di
scratchpad. Dei quattro candidati che l'inventario segnala, tre sono byte e restano dove sono.

**Il modo relativo a `SP` servirebbe a un'altra cosa**, e vale la pena dirlo perché è il seguito
naturale: non alle locali, che qui sono statiche per progetto e senza ricorsione (§12.1), ma alla
**rientranza di `eval`** — cioè a `FN` con argomenti, dove il valutatore deve chiamare sé stesso
sull'espressione del corpo. È lì che il costo di un modo di indirizzamento nuovo si ripagherebbe.

### La regola

Stato e argomenti non si condividono mai. Le locali sì, **ma solo con il grafo delle chiamate in
mano**, e la tabella va scritta nel sorgente perché è la sola documentazione che il compilatore non
può verificare.

## 7. Cosa scrivere l'interprete ha insegnato

Questa sezione è il registro degli errori, tenuto perché ognuno indica una proprietà della macchina o
del metodo.

### Il dispatch: ordine, uscita anticipata, e perché non una hashmap

Il dispatch delle istruzioni è la parte più calda dell'interprete dopo l'aritmetica, e tre interventi
successivi l'hanno ridotto misurando ogni volta.

**Ordinare la tabella per frequenza: −19%.** Vedi sotto.

**Uscire da `match` prima di salvare il cursore: −7,3%.** Il 45% delle chiamate a `match` fallisce, e
la versione precedente salvava e ripristinava il cursore anche quando il primo carattere già non
combaciava — venti cicli buttati per ogni tentativo a vuoto. Provando il primo carattere prima di
salvare, il costo medio di una chiamata scende **da 46 a 31 cicli** e `match` da 12,6% a 9,2% del
programma. Zero byte in più.

**Riconoscere l'assegnazione nuda prima della tabella: −10,5%.** È l'intervento che ha reso il resto
irrilevante, e viene da una domanda sbagliata. Cercando se convenisse una struttura di ricerca ho
guardato *dove* fallivano i tentativi, e si è visto che un'assegnazione come `D=D+1` **percorre
l'intera tabella di quindici voci** prima di cadere nel ramo finale — ed è l'istruzione più frequente
dentro un loop. Una lettera seguita da `=` non può essere una parola chiave, perché nessuna è lunga
un carattere: due istruzioni di controllo saltano tutta la tabella. Venti byte di codice, e
l'esecuzione dei primi scende da 1.223.129 a **1.094.964 cicli**.

**Una ricerca binaria: no, e la premessa che sia a tempo costante non regge.** È logaritmica, non
costante, e su quindici voci fa **3,9 confronti in media** contro 1 per `IF`, 2 per `GOTO`, 3 per
`PRINT` — le tre più eseguite. La scansione lineare ordinata per frequenza batte la binaria quando la
distribuzione è **sbilanciata**, e quella degli statement BASIC lo è moltissimo; la binaria è ottima
quando gli accessi sono uniformi, che non è questo caso. In più ogni confronto binario è **a tre vie**,
minore/uguale/maggiore, mentre `match` ne fa una sola, e l'ordinamento alfabetico che la binaria
richiede è incompatibile con l'ordinamento per frequenza che oggi vale il 19%.

**Una hashmap indicizzata per lettera iniziale: non conviene, e il tetto è basso.** I numeri:

| | |
|---|---|
| tetto teorico del guadagno | **2,6%** del programma — tanto valgono tutte le chiamate fallite |
| bucket massimo | 3 voci, sulla lettera `R` |
| tabella densa 26 × 3 × 4 byte | 312 byte, il 13% dell'interprete |
| tabella sparsa con indice a 26 byte | 86 byte |
| costo dell'indicizzazione | ~21 cicli per dispatch: leggere il carattere, sottrarre `'A'`, due `ASLC`, `TCB`, un accesso indicizzato |

Il tetto è 2,6% perché l'uscita anticipata ha già reso i tentativi a vuoto quasi gratis: una chiamata
fallita costa 31 cicli, di cui una ventina sono il confronto che serve comunque. La hashmap ne
risparmierebbe la metà e ne aggiungerebbe 21 di indicizzazione.

**E la disambiguazione per lunghezza non basta**: nel bucket `R` ci sono `REM`, `RETURN` e `RUN`, e
`REM` e `RUN` hanno entrambe tre caratteri. Servirebbe un confronto sul secondo carattere per quel
bucket, cioè un caso particolare nel codice.

La conclusione è che con quindici parole chiave la scansione lineare ordinata per frequenza è già
vicina all'ottimo: **`IF` costa un tentativo, `GOTO` due, `PRINT` tre**, e sono le tre più eseguite.
Una hashmap diventa conveniente quando le parole chiave sono cinquanta, non quindici — e a quel punto
il problema è la ROM, non i cicli.

### La tabella di dispatch va ordinata per frequenza

Non è un bug ma vale più di molte ottimizzazioni: il dispatch delle istruzioni è una **scansione
lineare** della tabella delle parole chiave, e ogni voce che precede costa un confronto di stringa
completo. Aggiungendo `FOR`, `NEXT`, `INPUT`, `REM`, `NEW` e `STOP` li avevo messi in coda a `PRINT`,
spingendo `IF` e `GOTO` in nona e decima posizione — e il programma dei primi, che usa `IF` e `GOTO` a
ogni riga, è passato da 1.392.702 a **1.741.631 cicli, +25%**.

Riordinare la tabella per frequenza — `IF`, `GOTO`, `PRINT`, `NEXT`, `LET` in testa — recupera 324.000
cicli, il **19%, a costo zero**: sono gli stessi byte in ordine diverso. Il sorgente lo dice in un
commento, perché è il tipo di cosa che si perde alla prossima aggiunta.

### Sei bug

**Tre collisioni di slot.** Lo slot del flag di controllo era anche la base della tabella di dispatch;
il byte dell'operatore in `eval` era anche la relazione salvata in `st_if`; il byte del conteggio
cifre era anche la precedenza in `eval`. Le prime due si manifestavano **solo in modo programma**,
perché in modo diretto il chiamante non toccava lo slot conteso: `IF 1=1 THEN GOTO 30` funzionava da
tastiera e non dentro `RUN`. La terza era innocua ma dipendeva dall'ordine delle chiamate.

**Una base persistente usata come argomento.** La base delle 26 variabili era anche il puntatore
della stringa da stampare, e `puts` avanzava su di essa. `st_list` la ripristinava a mano, la routine
del messaggio d'errore no: quindi **dopo `WHAT?` le variabili puntavano al testo del messaggio** e
`PRINT A` restituiva 19968. Nello stesso punto `NO LINE` e `NO GOSUB` non avevano mai funzionato,
perché passavano il messaggio in `AC` mentre `puts` lo leggeva dalla memoria.

**Due routine che si rubavano lo slot dell'operatore.** `eval` teneva l'operatore in attesa nello slot
45 e `apply` lo usava come temporaneo: dopo aver applicato un operatore a precedenza maggiore,
l'operatore in attesa era diventato quello appena applicato. **`PRINT 1*10+1` dava 10** e
`PRINT 2*10+3` dava 60, cioè `2*10*3`. Il difetto c'era dal primo giorno e nessuna delle 35 prove lo
copriva: c'erano `1+2*3`, `(1+2)*3` e `2*(3+4*(5-1))`, ma **mai un `a*b+c`** — il solo caso che drena
un operatore prima di spingerne un altro. È il più grave dei sei, perché dava aritmetica sbagliata in
silenzio, e l'ho trovato indagando su un `FOR` annidato che sembrava rotto e invece era corretto.

**Un `EOR` su `CH` che allora non esisteva.** `setsign` invertiva il flag di segno del secondo operando con
`LDC / EOR #1 / STC`: ma `LDC` carica `CH`, `EOR` opera su `AC`, `STC` risalva `CH` intatto. Il segno
del secondo operando non veniva **mai** invertito, quindi `-3*-4` dava −12. Il bug c'era dal primo
giorno.

Con allocazione statica e nessun frame, la classe delle collisioni non ha rete di sicurezza. L'unica
difesa è la tabella di allocazione in testa al sorgente, e **quattro volte su quattro è stata la
tabulazione a trovare il problema, non l'esecuzione**: le prove passavano.

### Tre errori di metodo

**Un numero pubblicato senza verificarlo.** Avevo documentato 299.787.125 cicli per il programma dei
primi: era il conteggio di un `run` a limite fisso che continuava a girare nel loop di attesa input
dopo la fine del programma, quindi misurava l'attesa. La cifra vera è 150 volte più bassa. Il modo
giusto è fermarsi sull'output atteso, non su un numero di passi.

**Prove che controllavano la cosa sbagliata, due volte.** Verificando la correzione del bug di `puts`,
il mio primo test cercava `5` nell'output e lo trovava nell'eco dell'input `A=5`, dando "ok" su un
risultato sbagliato.

E la regressione stessa era debole nello stesso modo: cercava l'atteso **per contenenza**, quindi il
caso `-3*-4` con atteso `12` passava trovando `12` dentro `-12`. È così che il bug del segno è
sopravvissuto a venticinque prove. Ora il confronto sulle righe di risposta è per uguaglianza, e la
prima cosa che ha fatto è stata bocciare un'altra mia asserzione sbagliata — un caso che si aspettava
`-12` da `-3*-4`. **Una prova che non può fallire non è una prova.**

**Commenti divergenti dal codice.** Sei intestazioni di routine citavano gli slot di due revisioni
prima, `puts` dichiarava un puntatore che non usava più, la tabella in testa era quella vecchia
affiancata alla nuova invece che sostituita, e un commento diceva `nextc non usato qui: rileggo il
flag` accanto a **istruzioni morte** — un `LDC` il cui risultato veniva sovrascritto dalla riga
successiva, residuo di una versione precedente. Cercare quei commenti ha portato a riscrivere tre
routine di gestione del testo, che sono passate da 17, 18 e 18 istruzioni a 6, 9 e 9.

### Cinque aggiunte all'ISA che vengono da qui

| Aggiunta | Perché è emersa |
|---|---|
| `LDC addr`, `STC addr` | `STC >CONDATA` non assemblava: la prima routine di I/O scritta |
| `PHA`, `PLA`, `PHB`, `PLB` | senza push non esiste modo di conservare `AC` attraverso una chiamata, e ogni routine si inventava una variabile che diventava un argomento nascosto |
| `NOT` | era promesso negli alias come `EOR` contro una word di tutti uno, mai allocata |
| `NEG` | negare un valore in `AC` richiedeva tre istruzioni e un temporaneo |
| operando implicito `(BP)` | metà dell'interprete è scansione di testo |
| `ASLC`, `LSRC` | la moltiplicazione compatta esiste solo perché `CH` si può scorrere |

Due di queste sono gratis in hardware perché il driver di costante sul bus `A` esisteva già per
`INC`/`DEC`: `NOT` è `0xFF` in XOR, `NEG` è `0x00` in sottrazione.

E una nota sul criterio: `NOT` e `NEG` insieme hanno fatto risparmiare **4 byte** su questo programma.
Si giustificano sul principio — chiudono una promessa della spec e non costano hardware — non sulla
resa misurata. È il contrario del caso `(BP)`, dove la resa era l'argomento principale.

### Un dettaglio da testare, non aggirare

`NEG` su `0x8000` lascia `0x8000` e alza `V`, perché il negato non è rappresentabile. `PRINT 0-32768`
stampa `-32768` correttamente, ed è nella regressione.
