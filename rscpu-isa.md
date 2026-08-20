# RSCPU — Still Relative Simple CPU

Revisione 1.0 — proposta di ISA.

Convenzioni: `M8[a]` = byte all'indirizzo `a`; `M16[a]` = word little-endian
(`M8[a]` = LSB, `M8[a+1]` = MSB). Tutti gli accessi a 16 bit sono little-endian.

---

## 1. Registri

| Reg | Bit | Ruolo |
|-----|-----|-------|
| `AC` | 16 | accumulatore: aritmetica completa, logiche, unico registro che produce `C` e `V` |
| `BP` | 16 | base pointer: indirizzo dell'operando implicito `(BP)`, indice del modo flex `01`, aritmetica ridotta ad add/sub/cmp |
| `CH` | 8 | registro byte: trasferimenti a 8 bit, contatore di loop, aritmetica a 8 bit |
| `F` | 8 | flag di stato; `SP` è un contatore a 5 bit separato, non visibile al software |
| `PC` | 16 | program counter |

`AC`, `BP`, `PC` sono sempre letti e scritti a 16 bit; `CH` e `F` a 8 bit.

I nomi dei tre registri architetturali cominciano con A, B e C, e il suffisso dei mnemonici segue
l'iniziale: nessun suffisso per `AC`, che è il caso normale, `B` per `BP`, `C` per `CH`. `ADD` somma
su `AC`, `ADDB` su `BP`, `ADDC` su `CH`; `LDA`, `LDB`, `LDC`; `CMP`, `CMPB`, `CMPC`. Il nome `BP` è
"base pointer" e non "index" perché il registro fa due lavori diversi — indirizzo diretto
nell'operando implicito `(BP)` e indice sommato a una base nel modo flex `01` — e solo il secondo è
un indice.

`BP` e `CH` sono registri indipendenti, non estensioni di `AC`: hanno le proprie
add/sub/cmp e non condividono con lui né i percorsi né le flag (§5).

### 1.1 Registro F

```
bit  7   6   5   4   3   2   1   0
    [ - ][ - ][ - ][ N ][ I ][ Z ][ V ][ C ]
```

`SP` **non sta in `F`**: è un contatore a 5 bit separato, non leggibile, non scrivibile e mai
salvato. Tenerlo dentro `F` era una comodità che non comprava niente una volta stabilito che il
software non lo vede, e costava il vincolo dei quattro bit

`F` è largo 8 bit e il software li vede tutti. Lo stack pointer non ne fa parte.

- `C` carry / not-borrow: dopo una sottrazione o una compare, `C = 1` ⇔ nessun prestito
- `V` overflow signed
- `N` segno del risultato: bit 15 per le operazioni a 16 bit, bit 7 per quelle a 8
- `Z` risultato nullo
- `I` interrupt enable (`1` = abilitati)
- `SP` a 5 bit, contatore separato, invisibile al software
- `F[7:5]` liberi, tre bit per flag future

Che `SP` sia fuori dal byte ha tre conseguenze, e nessuna è un dettaglio.

**Il salvataggio di `F` diventa un byte**, non una word con metà a zero: l'interrupt spinge il byte
basso e `RTI` lo riprende, e il nibble non compare mai su un bus.

**`SP` non può essere corrotto da un `RTI`**. Con `SP` dentro il byte salvato, un frame malformato
poteva riscriverlo: era la porta per il cambio di contesto — si costruiva a mano uno stack e si
saltava dentro con `RTI` — e ora quella porta è chiusa. In cambio la consistenza è automatica: la
sequenza spinge due slot e `RTI` ne toglie due, quindi `SP` torna al valore di partenza per
costruzione, senza che nessuno lo salvi.

**Tre bit di flag si sono liberati**, e il primo candidato è un `SO` appiccicoso di overflow di
stack, che chiuderebbe il punto aperto §10.1 al costo di un bit che ora c'è.

`C`, `V`, `N` e `Z` sono scritte dalle operazioni che le producono (§5) e da `FLG`
(§6), che raggiunge però solo `F[3:0]`, quindi non `N`. Non è una perdita: `N` è un
puro flag di risultato e forzarlo a mano non ha usi, mentre `I` sta nel nibble basso
proprio perché `SEI` e `CLI` devono esistere.

`SP` non è raggiungibile da `FLG`. Il solo percorso di scrittura da memoria è il
ripristino di `F` fatto da `RTI` (§7). Non esiste istruzione per leggere `F`.

---

## 2. Memoria

### 2.1 Mappa

Proposta, non vincolata dalla specifica iniziale.

| Range | Contenuto |
|-------|-----------|
| `0x0000–0x003F` | scratchpad interna, 64 byte, write-through verso RAM |
| `0x0040–0x007F` | stack, 32 slot × 16 bit, su chip come la scratchpad |
| `0x0080–0x7FFF` | RAM |
| `0x8000–0xBFFF` | I/O memory-mapped, incluso il timer di `IRQ1` |
| `0xC000–0xFFF7` | ROM (codice + costanti) |
| `0xFFF8–0xFFFF` | vettori di interrupt (4 × 16 bit) |

La decodifica di chip select è su `A[15:14]`: RAM `00`/`01`, I/O `10`, ROM `11`.

I vettori stanno in cima alla ROM, quindi il reset è leggibile a freddo senza overlay.
Sono read-only: un handler rimappabile a runtime si ottiene con un vettore che punta a
un `JMP` in RAM, non toccando il vettore.

Non c'è spazio di I/O separato. La finestra alta si raggiunge con `LDA`/`STA` in forma assoluta o con i
modi flex indiretti, che coprono tutti i 64 KB.

### 2.2 Scratchpad `0x0000–0x003F`

È l'area raggiungibile in 2 byte di istruzione: opcode più byte flex, campo a 6 bit.
Vista come 32 pseudo-registri a 16 bit, è di fatto il register file della macchina.

- **Lettura**: sempre e solo dalla scratchpad interna, nessun ciclo sul bus esterno.
- **Scrittura**: scratchpad **e** RAM esterna, write-through, con i cicli di bus
  relativi.
- **Snoop**: ogni scrittura con `EA[15:6] == 0` aggiorna la scratchpad, anche quando
  arriva dai modi flex `01`/`10`/`11` o da una `STA` assoluta. Senza, la scratchpad diventerebbe
  stale e la coerenza sarebbe a carico del software; costa un comparatore a 10 bit.
- **Conseguenza**: la RAM esterna in `0x0000–0x003F` non è mai letta dalla CPU, quindi
  qualunque cosa vi venga precaricata da un bootloader, un debugger o un DMA è
  invisibile. L'area è **privata della CPU**: niente DMA, niente periferiche mappate lì.
- **Reset**: micro-sequenza hardware che azzera i 64 byte con write-through, così
  scratchpad e RAM partono coerenti. Circa 128 cicli di bus, una volta sola.
- La scratchpad ha una porta di lettura interna indipendente dal bus esterno, altrimenti
  i modi flex non avrebbero il vantaggio dichiarato.

Accesso a 16 bit con `D = 63`: **caso riservato, comportamento non definito.** In
lettura il secondo byte sarebbe `(D+1) mod 64` = 0, perché l'indirizzo di scratchpad è a
6 bit e il carry si scarta. In scrittura invece il write-through passa da `MAR`, che è un
contatore a 16 bit senza wrap a 64 (§8): la scratchpad riceverebbe i byte 63 e 0, la RAM
esterna i byte 63 e 64, e le due copie divergerebbero. Allinearle richiederebbe un wrap
modulo 64 nel percorso di incremento di `MAR`, hardware speso per un caso senza utilità.
L'assemblatore deve rifiutare l'accesso a 16 bit con `D = 63`.

### 2.3 Stack

32 slot da 16 bit in `0x0040–0x007F`, indirizzo generato dal contatore `SP`:
`EA = 0x0040 + (SP << 1)`. Il nibble indicizza direttamente gli slot a 16 bit, quindi lo
scorrimento è un cablaggio e non un sommatore: `A[5:1] = SP`, `A[0]` seleziona il byte.

- Contiene indirizzi di ritorno, il byte basso di `F` per gli interrupt, e i valori spinti da `PHA` e
  `PHB`. `CH` non ha push: un byte in uno slot da 16 bit sarebbe metà slot buttato, e chi deve
  salvarlo lo estende in `AC` o usa la scratchpad.
- **`PHA` e `PLA` rendono esprimibile la disciplina "il chiamante salva"** (§12.1), che senza di loro
  non esisteva: prima una routine che dovesse conservare `AC` attraverso una chiamata era costretta a
  una variabile in memoria, e quella variabile diventava un argomento nascosto che nessuno poteva
  riusare. Con 32 slot il costo in profondità è trascurabile; con 8 non lo era.
- **Il budget di §2.3 diventa una somma sola**: gli slot spinti dai dati contano come quelli dei
  ritorni, quindi `d + 2 + h ≤ 16` va letto con `d` che include i `PHA` in corso. Un `PHA` senza `PLA`
  sul percorso di ritorno corrompe l'indirizzo di ritorno, e nessun hardware lo rileva.
- Cresce verso l'alto. `push`: scrive a `EA`, poi `SP ← SP+1`. `pop`: `SP ← SP-1`, poi
  legge da `EA`.
- `SP` è a 5 bit e wrappa in silenzio: **nessun rilevamento di overflow** (§10.1), ma con 32 slot e
  un picco misurato di 10 il caso è remoto.
- Sta fuori dalla scratchpad, quindi push e pop usano il bus esterno.
- Reset: `SP = 0`.

**Lo stack è su chip**, nella stessa memoria della scratchpad: un solo array da 128 byte con due
sorgenti di indirizzo, `SPA` per la scratchpad e `SP` per lo stack. Non serve una seconda porta,
perché un accesso a operando e un accesso a stack non capitano nello stesso ciclo, e il comparatore
di snoop si **semplifica**, da `EA < 64` a `EA < 128`.

Ne segue che `JSR`, `RET` e i push non escono sul bus: `RET` passa da 6 cicli a 3, `JSR addr` da 10
a 7, `PHA` e `PLA` da 6 a 3, `RTI` da 9 a 5.

**Quanto vale, misurato A/B** sullo stesso identico codice, commutando solo dove vive lo stack:

| Carico | In RAM | Su chip | |
|---|---|---|---|
| interprete BASIC, sola esecuzione | 1.376.801 | 1.223.129 | **−11,2%** |
| interprete BASIC, sessione intera | 1.681.584 | 1.525.655 | −9,3% |
| programma di test, tre algoritmi | 6.357.917 | 6.357.899 | −0,0003% |

Lo scarto fra le due righe estreme è il dato interessante e dice a cosa serve davvero la cosa: il
programma di test chiama tre routine in tutto e non guadagna **niente**, l'interprete guadagna un
nono. **Il caching dello stack non accelera il calcolo, accelera le chiamate**, e paga solo dove il
codice è strutturato in routine piccole — cioè in un interprete, non in un ciclo numerico.

La sessione intera guadagna meno dell'esecuzione pura perché include l'attesa della console, che è
tempo morto e non dipende dallo stack.

**Lo stack decresce**: il push decrementa e poi scrive, il pop legge e incrementa. Con `SP` a zero
al reset il primo push va allo slot 31.

Budget dei 32 slot:

| Slot | Uso |
|------|-----|
| 4–31 | 28 livelli fra annidamento di `JSR` e registri salvati con `PHA`/`PHB` |
| 0–3 | un evento di interrupt: `F`, `PC` di ritorno, e due push per l'handler |

Una chiamata costa 1 slot, un evento di interrupt ne costa 2. Nessun hardware impone la
partizione, quindi il vincolo reale è di occupazione totale:

```
d_utente + 4 ≤ 32
```

**I quattro slot riservati non sono un numero tondo scelto a occhio**: sono il minimo per un handler
che salva quello che tocca. La cornice di interrupt occupa due slot, `F` e il `PC` di ritorno, e
l'handler della tastiera dell'interprete BASIC ne usa altri due con `PHA` e `PHB`, tenendo `CH`
parcheggiato in `AC` invece di spingerlo. Cinque servirebbero solo a un handler che salva `CH` in
modo indipendente.

Il picco misurato dell'interprete BASIC, con dentro `GOSUB`, la divisione e l'handler della console,
è di **10 slot su 32**. I 28 disponibili al programma lasciano un fattore tre.

**Centoventotto byte di memoria su chip in tutto**, 64 di scratchpad e 64 di stack: la stessa
quantità della RAM interna di un 8051, e il progetto si chiude qui. È la voce di costo che pesa di
più sull'aggettivo "semplice" nel nome, molto più dei venti opcode aggiunti strada facendo.

Il caso di riferimento `d = 28` esaurisce esattamente i 32 slot: un handler che chiama
sottoprogrammi lo fa a spese della profondità del codice utente. Quattordici livelli non sono
generosi in assoluto, ma sono il doppio di quello che serve all'interprete BASIC di §13, che ne usa
sette al massimo: il problema è allontanato, non risolto in via di principio. Poiché `I` viene
azzerata all'ingresso gli interrupt non si annidano, quindi il termine `2` compare una
volta sola; un `SWI` eseguito dentro un handler lo farebbe comparire due volte e va
evitato (§7).

L'overflow wrappa e sovrascrive lo slot 0, cioè l'indirizzo di ritorno più esterno: si
manifesta come un ritorno in un punto plausibile ma sbagliato, che è il modo peggiore di
sbagliare (§10.1).

### 2.4 Vettori

| Indirizzo | Sorgente | Priorità |
|-----------|----------|----------|
| `0xFFF8` | reset | — |
| `0xFFFA` | softint (`SWI`) | — |
| `0xFFFC` | `IRQ1` (timer) | alta |
| `0xFFFE` | `IRQ2` | bassa |

Ciascun vettore è una word little-endian con l'indirizzo dell'handler.

---

## 3. Formato istruzioni

L'opcode codifica **nei 2 bit alti la lunghezza dell'istruzione**, così il sequencer sa
quanti byte prelevare senza guardare oltre e senza tabelle:

| `op[7:6]` | Byte totali | Classe | Range | Usati |
|-----------|-------------|--------|-------|-------|
| `00` | 1 | implicita, operando implicito o nessun argomento | `0x00–0x3F` | 31 |
| `01` | 2 | opcode + **byte flex** | `0x40–0x7F` | 29 |
| `10` | 2 | opcode + 1 byte semplice (imm8 / rel8) | `0x80–0xBF` | 36 |
| `11` | 3 | opcode + 2 byte (addr16 / imm16) | `0xC0–0xFF` | 8 |

Dentro ogni classe gli opcode sono assegnati in blocchi contigui per registro di
destinazione, e ogni blocco è aperto in coda: l'ordine è una comodità per chi legge le
tabelle e scrive il decoder, non un vincolo di decodifica.

### 3.1 Byte flex

```
bit  7   6   5   4   3   2   1   0
    [ MODE ] [       D / imm6      ]
```

| MODE | Nome | Indirizzo effettivo | Note |
|------|------|---------------------|------|
| `00` | `DIR` | `EA = D` | scratchpad, zero cicli di bus in lettura |
| `01` | `BPD` | `EA = BP + M16[D]` | base a 16 bit in scratchpad, `BP` come indice |
| `10` | `P0` | `EA = M16[0] + D` | base in `M[0..1]`, offset 6 bit unsigned |
| `11` | `P2` | `EA = M16[2] + D` | base in `M[2..3]`, offset 6 bit unsigned |

Per le istruzioni a 16 bit l'operando è `M16[EA]`; per quelle a 8 bit è `M8[EA]`.

Nei modi `01`/`10`/`11` l'`EA` è a 16 bit e copre tutti i 64 KB, ma le word usate per
formarlo — `M16[D]`, `M16[0]`, `M16[2]` — vengono sempre dalla scratchpad, quindi il
calcolo dell'indirizzo non costa cicli di bus.

**Come alleggerire la scratchpad quando finisce.** Le variabili poco usate non devono starci: un
blocco in RAM dietro `M16[0]` o `M16[2]`, indirizzato con `(0),n` o `(2),n`, costa **gli stessi 2 byte
di istruzione** della forma diretta e tre cicli in più, e un solo slot puntatore copre 64 byte di
dati. La forma assoluta a 3 byte conviene solo quando entrambi gli slot puntatore sono impegnati.

Le basi dei modi indicizzati sono l'eccezione: quelle devono stare in scratchpad per costruzione,
perché il campo `D` è a 6 bit. Nell'interprete BASIC di §13 questa distinzione ha portato
l'occupazione da 57 byte a 36, al prezzo di 4 byte di codice e dello 0,8% di cicli.

Il modo `01` è "base in memoria, indice in registro": `D` seleziona uno dei 32 puntatori
a 16 bit della scratchpad e `BP` scorre, quindi l'indice varia senza mai riscrivere il
puntatore. `D` dispari dà un puntatore disallineato: permesso, senza motivo di usarlo.

I modi `10`/`11` sono il duale: base fissa in `M16[0]`/`M16[2]`, offset costante
nell'istruzione, due puntatori attivi contemporaneamente per le copie memoria→memoria
senza consumare `BP`.

Il `D` di tutti i modi indirizza la scratchpad, e la lettura a 16 bit prende il secondo
byte a `(D+1) mod 64`, con `D = 63` riservato (§2.2).

---

## 4. Set istruzioni

68 mnemonici e 104 encoding, più 14 alias dell'assemblatore (§4.8). Un mnemonico è un'operazione, non un encoding: la forma
dell'operando decide quale encoding viene emesso, e l'assemblatore sceglie sempre il più
corto che funziona. La numerazione degli opcode è quella di §11.

Nelle tabelle gli opcode sono in esadecimale senza prefisso. `m` è l'operando in memoria
qualunque forma abbia, `k` un immediato.

Convenzione dei mnemonici: nessun suffisso = `AC`, suffisso `B` = `BP`, suffisso `C` = `CH`,
cioè l'iniziale del registro (§1).
Il suffisso indica il registro di destinazione, non la larghezza — `ADDC` opera su un byte
perché `CH` è a 8 bit. Nelle operazioni che non hanno un registro di destinazione (§4.5) il
suffisso `C` resta a indicare gli 8 bit. `ORA` è l'unica irregolarità, con la `A` finale che
vale `AC` come nella tradizione 6502; l'alternativa regolare sarebbe `OR`, scomodo perché
collide con la parola chiave di molti assemblatori.

### 4.1 Forme degli operandi

| Sintassi | Significato | Encoding | Byte |
|---|---|---|---|
| `#k` | immediato, zero-esteso | classe `10`, o `11` per `LDA` a 16 bit | 2 o 3 |
| `d` | operando in scratchpad, `d ≤ 63` | flex modo `00` | 2 |
| `(d),BP` | base a 16 bit in `M16[d]`, indice `BP` | flex modo `01` | 2 |
| `(0),n` | base in `M16[0]`, offset `n ≤ 63` | flex modo `10` | 2 |
| `(2),n` | base in `M16[2]`, offset `n ≤ 63` | flex modo `11` | 2 |
| `addr` | indirizzo assoluto, tutti i 64 KB | classe `11` | 3 |
| `AC` `BP` `CH` | registro | classe `00` | 1 |
| `etichetta` | spiazzamento relativo, solo branch | classe `10` | 2 |

Le parentesi dicono che in quella posizione c'è un puntatore, non l'operando: `LDA 4` prende la
word che sta in 4, `LDA (4),BP` prende quella all'indirizzo che sta in 4 spostato di `BP`, e
`LDA (BP)` quella all'indirizzo che sta in `BP`.

**`(BP)` non è un modo flex ma un operando implicito**, e per questo è un'istruzione da un byte:
non c'è byte flex da prelevare, e non c'è somma da fare, perché `BP` pilota già il bus indirizzi e
`MAR` si carica in un ciclo. `LDC (BP)` è 1 byte e 4 cicli contro i 2 byte e 6 cicli di
`LDC (d),BP`, dove il modo `01` spende due passate di ALU per sommare base e indice a ogni accesso.

Le due forme non si sostituiscono: `(BP)` vuole `BP` come puntatore assoluto e conviene alle
scansioni con passo costante, il modo `01` vuole `BP` come indice su una base in memoria e conviene
agli accessi sparsi in una tabella. Nel crivello il ciclo interno usa la prima e quello esterno la
seconda.

`TCB` e `TBC` chiudono il buco fra `CH` e `BP`. Prima un byte diventava indice solo scrivendolo
nella metà bassa di una word tenuta a zero e rileggendola con `LDB`: 4 byte e 8 cicli. Ora è
un'istruzione da 1 byte e 3 cicli. `TCB` zero-estende, `TBC` prende il byte basso e scarta l'alto.

Il principio dietro entrambe: il campo modo del byte flex è pieno a 2 bit, ma lo spazio opcode non
lo è — la classe implicita ha 44 codici liberi su 64. Quando un modo di indirizzamento non entra
nei bit di modo, può entrare in un opcode. Le quattro forme flex condividono un solo opcode per operazione, perché il modo sta
nei due bit alti del byte flex (§3.1).

Regole di selezione, in ordine:

1. `#k` con `k ≤ 0xFF` dà la forma immediata a 2 byte. `k > 0xFF` è ammesso solo per `LDA`,
   che ha la forma a 3 byte; per le altre è un errore, non un troncamento silenzioso.
   `##k` forza la forma a 3 byte, ed è obbligatorio quando `k` è un'etichetta definita più
   avanti: un simbolo non ancora risolto vale zero, la forma corta verrebbe scelta nella
   prima passata e la lunghezza dell'istruzione cambierebbe dopo, spostando tutti gli
   indirizzi che seguono. `LDB #k` è sempre a 3 byte perché non ha forma corta.
2. Un valore o un'etichetta nudi: se il valore è noto all'assemblaggio ed è `≤ 63` si emette
   la forma diretta, 2 byte e nessun ciclo di bus; altrimenti la forma assoluta, se
   l'operazione ce l'ha. `ADD 1000` è quindi un errore, perché `ADD` non ha forma assoluta:
   la costante va portata in scratchpad, o l'indirizzo in `M16[0]`.
3. Eccezione: un accesso a **16 bit** con `d = 63` è riservato (§2.2), quindi l'assemblatore
   emette la forma assoluta e avvisa che costa 3 byte e 5 cicli invece di 2 e 2. Per gli
   accessi a 8 bit `d = 63` va bene.
4. `<` e `>` davanti all'operando forzano rispettivamente la forma corta e quella assoluta,
   per quando la scelta automatica non è quella voluta.

### 4.2 Operazioni su `AC`

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `LDA` | `AC ← m` | `N Z` | `#k` 90 · `#k16` C2 · flex 40 · `(BP)` 0C · `addr` C0 · `BP` 07 · `CH` 08 |
| `STA` | `m ← AC` | — | flex 41 · `(BP)` 0D · `addr` C1 |
| `ADD` | `AC ← AC + m` | `C V N Z` | `#k` 91 · flex 42 |
| `SUB` | `AC ← AC - m` | `C V N Z` | `#k` 92 · flex 43 |
| `CMP` | `AC - m`, scartato | `C V N Z` | `#k` 93 · flex 44 |
| `AND` | `AC ← AC & m` | `N Z` | `#k` 94 · flex 45 |
| `ORA` | `AC ← AC \| m` | `N Z` | `#k` 95 · flex 46 |
| `EOR` | `AC ← AC ^ m` | `N Z` | `#k` 96 · flex 47 |
| `ADC` | `AC ← AC + m + C` | `C V N Z` | `#k` A0 · flex 59 |
| `SBC` | `AC ← AC - m - ¬C` | `C V N Z` | `#k` A1 · flex 5A |
| `TST` | `AC & m`, scartato | `N Z` | `#k` 97 · flex 48 |
| `ROL` | rotate left a 17 bit di `{C, AC}` | `C N Z` | 0A |
| `ROR` | rotate right a 17 bit di `{AC, C}` | `C N Z` | 0B |
| `WAIT` | ferma la CPU al confine di istruzione fino alla prossima richiesta di interrupt | — | 1F |
| `PHA` | spinge `AC` sullo stack | — | 19 |
| `PLA` | riprende `AC` dallo stack | `N Z` | 1A |
| `ASL` | shift left, bit 0 ← 0, `C` ← bit 15 | `C N Z` | 14 |

`LDA BP` e `LDA CH` sono trasferimenti fra registri: il primo copia i 16 bit, il secondo
zero-estende gli 8 di `CH`. Non hanno un'operazione inversa nella stessa riga, perché la
destinazione cambia mnemonico: `AC` verso `BP` è `LDB AC`, `AC` verso `CH` è `LDC AC`.

I cinque scorrimenti coprono le combinazioni utili: `ROL` e `ROR` fanno entrare `C`, `ASL` e `LSR`
fanno entrare zero, `ASR` ricopia il bit di segno. In hardware la differenza è un mux a tre vie su un
solo bit, quello che entra nella posizione liberata, e lo shifter c'è già per `ROL`/`ROR`.

Due dei cinque si potrebbero sintetizzare e uno no. `LSR` è `CLC` più `ROR`, 3 byte e 6 cicli contro
1 e 3, quindi aggiunge densità. `ASR` invece non è sintetizzabile a costo ragionevole: `ROR` porta
`C` nel bit 15, quindi per conservare il segno bisognerebbe leggere il bit 15, impostare `C` di
conseguenza e poi ruotare — un test, un salto e due `FLG`. Come `DNZ`, aggiunge una capacità e non
una scorciatoia, ed è quello che rende possibile la divisione signed per potenze di due.

**Nota di implementazione**: con l'ALU a 8 bit gli scorrimenti a destra vanno eseguiti **passata alta
prima**, perché il bit che esce dal byte alto entra in quello basso; `ROL` e `ASL` vanno invece bassa
prima. È l'unico caso in cui l'ordine delle due passate si inverte, e il registro di carry interno fa
da tramite nelle due direzioni.

Le tre logiche su `CH` esistono **solo con immediato**, ed è una scelta e non una svista: una
maschera è nota a chi scrive il codice, quindi la forma flex sarebbe stata tre encoding per un caso
che non si presenta. Non producono flag, come tutta l'aritmetica su `CH` (§5), e questo le rende
sicure dentro un handler di interrupt: non disturbano una catena di riporto in corso.

Senza di loro un byte di flag non si poteva manipolare: alzare un bit conservandone un altro
richiedeva di scrivere il byte per intero distinguendo tutti i casi, o un giro attraverso `AC`.
L'interprete BASIC ci è inciampato tre volte prima che le aggiungessi.

Su `CH` ci sono `ASLC` e `LSRC`, una passata sola e quindi **2 cicli invece di 3**. Non c'è la
rotazione, che è un caso più particolare, e non c'è lo scorrimento aritmetico: un byte signed si
scorre a destra passando da `AC`, e per farlo va prima **esteso in segno**, cosa che nessuna
istruzione fa — `LDA CH` zero-estende. Serve una maschera a 16 bit in scratchpad e un salto, ed è la
lacuna più visibile che resta nella manipolazione a byte.

Le logiche esistono solo su `AC` e coprono le tre funzioni che servono: `AND` azzera bit,
`ORA` li mette a uno, `EOR` li inverte, e `TST` applica la maschera senza scrivere il
risultato — sta a `AND` come `CMP` sta a `SUB`. Il complemento non ha istruzione dedicata
perché è `EOR` contro una word di tutti uno; la negazione a due complementi è quello più
`ADD #1`.

`WAIT` non aggiunge **niente** al percorso dati e niente alla memoria di stato: il sequenziatore è già
una macchina a stati, e `WAIT` è uno stato il cui successore è sé stesso finché la linea di richiesta
non si alza. Nello sketch di §14 è una microistruzione con un salto condizionato su di sé. Non serve un
bistabile dedicato, perché lo stato dove stare c'è già.

`WAIT` **abilita gli interrupt**, cioè pone `I` a uno prima di fermarsi. È una scelta e non un
automatismo: fermarsi con gli interrupt mascherati sarebbe un blocco definitivo, e l'unica sveglia
possibile sarebbe il reset. Il prezzo è che `WAIT` ha un effetto collaterale su `F`, quindi dentro una
sezione critica va usata sapendo che la sezione critica finisce lì.

**Il timeout non richiede niente**: viene dal timer, che è una sorgente di interrupt come le altre. Chi
vuole aspettare al massimo *n* millisecondi arma il timer e poi esegue `WAIT`; l'istruzione resta di un
byte e senza operandi.

`WAIT` va **dentro** il ciclo di attesa e non al posto suo, perché si sveglia a ogni interrupt e non
solo a quello atteso: la condizione va comunque riprovata.

**Stato di verifica**: l'opcode è definito e la grammatica lo assembla, ma l'integrazione nell'attesa
di `getc` dell'interprete BASIC blocca l'esecuzione, e la causa non è isolata. Il codice consegnato usa
ancora il ciclo a interrogazione, e i numeri di confronto raccolti non sono affidabili.

`NOT` e `NEG` non richiedono nessun percorso dati nuovo, ed è la ragione per cui costano un byte e tre
cicli: **usano il driver di costante sul bus `A`** che già serve a `INC`/`DEC` e all'estensione di segno
dei branch (§8). `NOT` è `0xFF` in XOR su ciascuna metà, `NEG` è `0x00` in sottrazione con la catena di
riporto fra le due passate. Fino alla revisione precedente `NOT` era promesso come alias di un `EOR`
contro "una word di tutti uno" che nessuno aveva mai allocato: una promessa non mantenuta per tre
revisioni.

Attenzione a `NEG` su `0x8000`, l'unico valore il cui negato non è rappresentabile: il risultato resta
`0x8000` e `V` va a uno. È il comportamento corretto e va testato, non aggirato.

`ADD` e `SUB` non prendono `C` in ingresso: quelle con carry sono `ADC` e `SBC`, e servono a due
cose. La prima è l'aritmetica oltre i 16 bit. La seconda è **eliminare un salto**: dopo una compare
il carry è già la condizione, quindi `ADC #0` somma uno se e solo se la condizione è vera, e un
`if (a > b) n++` diventa `CMPC` più `ADC #0` senza branch, dove prima servivano quattro istruzioni e
due salti.

Il trucco vale per la condizione che la compare mette su `C`, che è `≥`, non `>`. Per un `>` serve
scartare a parte il caso di uguaglianza con un `BEQ`, e resta comunque un salto in meno di prima:
`CMPC`, `BEQ`, `ADC #0` invece di `CMPC`, `BEQ`, `BCC`, `ADD #1`.

La tentazione è togliere anche il `BEQ` confrontando contro `pz+1` precalcolato, e in genere funziona
— ma con `pz = 255` il `pz+1` wrappa a zero, `C` diventa sempre 1 e la condizione è sempre vera.
Verificato nel simulatore: su una catena in cui nessun valore supera 255, la variante con `pz+1`
conta 2 elementi invece di 0. A parità di byte, perché il `BEQ` costa quanto l'`ADDC #1` del
precalcolo, la variante con il salto è quella da preferire — 2 cicli per iterazione non valgono una
precondizione sui dati.

Nota di naming: `ADC` e `ADDC` distano una lettera e fanno cose diverse — la prima somma su `AC` con
carry, la seconda su `CH` senza. È il prezzo della convenzione a suffisso, e si paga rileggendo il
codice più che scrivendolo. `ADC` e `SBC` esistono solo su `AC`; le varianti su `CH` per le catene a
byte restano da valutare.

### 4.3 Operazioni su `BP`

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `LDB` | `BP ← m` | — | `#k16` C5 · flex 49 · `AC` 06 |
| `PHB` | spinge `BP` sullo stack | — | 1B |
| `PLB` | riprende `BP` dallo stack | — | 1C |
| `TCB` | `BP ← zext(CH)` | — | 10 |
| `STB` | `m ← BP` | — | flex 4A |
| `ADDB` | `BP ← BP + m` | — | `#k` 98 · flex 4B |
| `SUBB` | `BP ← BP - m` | — | `#k` 99 · flex 4C |
| `CMPB` | `BP - m`, scartato | `C V N Z` | `#k` 9A · flex 4D |

Le forme flex con destinazione `BP` usate nel modo `01` calcolano l'`EA` con il valore
*precedente* di `BP`: sono read-then-modify, e `BP` cambia solo dopo che l'operando è stato
letto. `LDB (4),BP` è quindi un passo di list-walk, non un'istruzione inutile.

`LDB #k` è sempre la forma a 3 byte: `BP` non ha un immediato a 8 bit, quindi non c'è
scelta da fare. I due byte arrivano dal flusso di istruzioni e finiscono in `BPL` e `BPH`
come qualunque altro valore a 16 bit, senza percorso dati nuovo.

### 4.4 Operazioni su `CH`

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `LDC` | `CH ← m` | — | `#k` 9B · flex 4E · `(BP)` 0E · `addr` C6 · `AC` 09 |
| `TBC` | `CH ← BP[7:0]` | — | 11 |
| `STC` | `m ← CH` | — | flex 4F · `(BP)` 0F · `addr` C7 |
| `ADDC` | `CH ← CH + m` | — | `#k` 9C · flex 50 |
| `SUBC` | `CH ← CH - m` | — | flex 51 |
| `CMPC` | `CH - m`, scartato | `C V N Z` | `#k` 9D · flex 52 |
| `ANDC` | `CH ← CH & k` | — | `#k` A2 |
| `ORC` | `CH ← CH \| k` | — | `#k` A3 |
| `EORC` | `CH ← CH ^ k` | — | `#k` A4 |
| `ASLC` | shift left, bit 0 ← 0, `C` ← bit 7 | `C N Z` | 17 |
| `LSRC` | shift right, bit 7 ← 0, `C` ← bit 0 | `C N Z` | 18 |

Gli operandi in memoria sono byte, quindi le flag prodotte da `CMPC` sono quelle di
un'operazione a 8 bit e `LDC AC` prende solo `AC[7:0]`.

`SUBC #k` non ha un opcode proprio: l'assemblatore emette `ADDC #(0x100-k)`, che dà lo
stesso valore per l'aritmetica modulo 256. Nessuna delle due produce flag, quindi il
risultato si testa con `BCHZ` oppure, se serve l'ordine, con `CMPC #k`.

### 4.5 Destinazione in memoria

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `INC` | `m ← m + 1`, word | `N Z` | flex 53 |
| `DEC` | `m ← m - 1`, word | `N Z` | flex 54 |
| `INCC` | `m ← m + 1`, byte | `N Z` | flex 55 |
| `DECC` | `m ← m - 1`, byte | `N Z` | flex 56 |
| `STZ` | `m ← 0`, word | — | flex 57 · `(BP)` 12 |
| `STZC` | `m ← 0`, byte | — | flex 58 · `(BP)` 13 |
| `DNZ` | `AC ← m`; se `m ≠ 0` allora `m ← m-1`, word | `N Z` su `m` | flex 5B |
| `DNZC` | `CH ← m`; se `m ≠ 0` allora `m ← m-1`, byte | `N Z` su `m` | flex 5C |

Sono le sole operazioni che scrivono in memoria un risultato calcolato, e le sole il cui
operando è insieme sorgente e destinazione. Esistono perché un contatore in memoria altrimenti
costa tre istruzioni — carica, modifica, riscrivi — più il branch, e i contatori in memoria
sono la norma dato che `CH` è un registro solo.

`DEC` più `BNE` chiudono un loop su una word di scratchpad in 4 byte e 4 cicli di bus;
`DECC` più `BNE` su un byte negli stessi 4 byte ma 3 cicli, perché il write-through è di un
byte solo. Senza queste istruzioni la stessa cosa costa 8 byte e 9 cicli.

Aggiornano `N` e `Z` e lasciano intatte `C` e `V`, per lo stesso motivo che rende trasparente
l'aritmetica su `BP` e `CH`: aggiornare un contatore non deve rompere una catena di carry o un
confronto unsigned in corso. `Z` invece serve, perché è la ragione per cui l'istruzione esiste.

`DNZ` e `DNZC` sono la primitiva dei semafori, e sono **le sole istruzioni di questa ISA che
aggiungono una capacità invece che densità**. Leggono l'operando, lo copiano nel registro — `AC` per
la word, `CH` per il byte — e lo riscrivono decrementato solo se non era già zero. Il valore
restituito è quello *prima* del decremento, quindi dice in una volta sia se il token è stato preso
sia quanti ce n'erano.

La ragione per cui servono è che la sequenza equivalente non è atomica. `LDC d`, `CMPC #0`,
`BEQ`, `DECC d` sono quattro istruzioni, e un interrupt accettato fra la prima e l'ultima lascia due
contesti convinti di aver preso lo stesso token: verificato nel simulatore iniettando un interrupt
dopo la prima e dopo la terza istruzione, il semaforo finisce a `255` in entrambi i casi. `DNZC` è
una istruzione, e gli interrupt sono accettati solo al confine di istruzione (§7), quindi un
"dentro" non esiste.

`STZ` e `STZC` non aggiornano nessuna flag, perché il valore scritto è noto: vale lo stesso
argomento delle load immediate. Servono a due cose — azzerare una variabile senza consumare
`AC`, e soprattutto azzerare un byte in memoria senza consumare `CH`, che è l'unico registro
byte. Il secondo caso è quello che paga: il ciclo interno del crivello scrive zeri
nell'array e senza `STZC` gli serve `CH`, che nello stesso giro serve per leggere il flag.

Non hanno forma immediata né forma registro: `INC AC` è `ADD #1`, `INC BP` è `ADDB #1`.

Costo in hardware: un driver di costante sul bus `A`, con due soli valori `0x00` e `0xFF`
(§8). L'ALU non guadagna nessuna funzione — `INC` è `0x00 + operando` con carry-in a 1, `DEC`
è `0xFF + operando` con carry-in a 0, e sulle forme a 16 bit la costante si ripete su entrambe
le passate mentre il carry si propaga.

### 4.6 Controllo

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `JMP` | `PC ← destinazione` | — | `addr` C3 · `BP` 04 |
| `JSR` | `push PC_next`, `PC ← destinazione` | — | `addr` C4 · `BP` 05 |
| `RET` | `pop → PC` | — | 01 |
| `RTI` | `pop → PC`, `pop → F` | tutte | 02 |
| `SWI` | `push F`, `push PC_next`, `I ← 0`, `PC ← M16[0xFFFA]` | `I` | 03 |
| `BR<cc>` | se `cc` vera: `PC ← PC_next + sext(rel8)` | — | 80–8F |
| `DJNZ` | `CH ← CH-1`; se `CH ≠ 0` salta | — | 9E |
| `NOP` | — | — | 00 |

`JMP BP` e `JSR BP` sono `PC ← BP`, cioè due trasferimenti fra registri, `BPL` verso `PCL` e
`BPH` verso `PCH`, senza nessun accesso in memoria (§8). Per questo `JMP (BP)` sarebbe una
notazione sbagliata: le parentesi suggeriscono `M[BP]`, che non è quello che accade — ed è
anche il motivo per cui `BP` compare senza parentesi in tutte le forme registro.

`JMP BP` è il trasferimento di controllo più economico dell'ISA, 1 byte e 1 ciclo di bus
contro i 3 e 3 della forma assoluta, e conviene già a partire da due salti allo stesso
indirizzo dentro un loop. `JSR BP` copre invece un buco che non si può aggirare: senza di
essa una chiamata indiretta è **impossibile**, non solo costosa, perché non c'è modo di
costruire un `JSR` con destinazione calcolata senza scrivere nel flusso di istruzioni. Una
tabella di salto è `LDB` dell'elemento in modo `(0),n` seguita da `JMP BP`.

`DJNZ` è un decremento e un branch fusi, 2 byte contro i 4 di `ADDC #0xFF` più `BCHNZ`.

Condizioni, `cc = op[3:0]`:

| `cc` | Mnem | Test | Uso |
|------|------|------|-----|
| `0000` | `BRA` | sempre | — |
| `0001` | `BEQ` | `Z = 1` | uguaglianza |
| `0010` | `BNE` | `Z = 0` | uguaglianza |
| `0011` | `BCS` | `C = 1` | `≥` unsigned dopo compare |
| `0100` | `BCC` | `C = 0` | `<` unsigned dopo compare |
| `0101` | `BVS` | `V = 1` | overflow dopo aritmetica |
| `0110` | `BVC` | `V = 0` | overflow dopo aritmetica |
| `0111` | `BMI` | `N = 1` | segno del risultato |
| `1000` | `BPL` | `N = 0` | segno del risultato |
| `1001` | `BLT` | `N ⊕ V = 1` | `<` signed dopo compare |
| `1010` | `BGE` | `N ⊕ V = 0` | `≥` signed dopo compare |
| `1011` | `BCHZ` | `CH = 0` | contatori |
| `1100` | `BCHNZ` | `CH ≠ 0` | contatori |
| `1101` | `BBZ` | `BP = 0` | puntatori e contatori a 16 bit |
| `1110` | `BBNZ` | `BP ≠ 0` | puntatori e contatori a 16 bit |
| `1111` | — | riservata | — |

Il campo condizione è a 4 bit, cioè 16 opcode su 64 della classe, e la larghezza è dettata
da cosa serve testare. `N` non è utile senza un branch che lo legga, i branch vanno in coppia
perché non esiste un modificatore di negazione, e l'ordine signed richiede `N ⊕ V`: sono già
sei codici solo per il confronto. `BVS`/`BVC` restano perché rilevare l'overflow in
aritmetica è un uso indipendente dal confronto. `N ⊕ V` è uno XOR nel mux delle condizioni.

Gli ultimi quattro non leggono `F`: guardano le uscite del registro attraverso uno
zero-detect combinatorio, 8 ingressi per `CH` e 16 per `BP`, cablato nel mux delle
condizioni. Sono la ragione per cui l'aritmetica su `BP` e `CH` non produce `Z`, e questo ha
due effetti:

- `BP` e `CH` sono trasparenti alle flag. Lo stato prodotto da un confronto su `AC`
  sopravvive a qualunque manipolazione di puntatori e contatori messa in mezzo, senza
  eccezioni da ricordare.
- Il test non è legato al punto in cui l'operazione è avvenuta. `BBNZ` guarda il valore
  *attuale* di `BP`, quindi si può mettere in testa a un loop invece che subito dopo il
  decremento, e resta valido anche se in mezzo passa altro codice.

Non è un risparmio di hardware: si spendono due zero-detect combinatori per togliere un
termine di enable sul load di `F`. Si paga in gate per guadagnare in ortogonalità.

I mnemonici non usano la forma corta `BCZ`/`BXZ` perché nei branch la lettera `C` significa
già carry, e `BCZ` accanto a `BCS`/`BCC` si legge male.

La condizione libera è tenuta da parte per un test composto: `Z ∨ (N ⊕ V)` per il `≤` signed,
oppure `Z ∨ ¬C` per quello unsigned, che oggi costano due branch. Ci sta uno solo dei due
(§10.7).

### 4.7 Flag

| Mnem | Semantica | Flag | Encoding |
|---|---|---|---|
| `FLG` | `#k` come maschera set/clear, vedi §6 | `C V Z I` | 9F |

### 4.8 Alias dell'assemblatore

Non consumano opcode.

| Alias | Emette | Note |
|---|---|---|
| `CLC` `CLV` `CLZ` `CLI` | `FLG #01` `#02` `#04` `#08` | |
| `SEC` `SEI` | `FLG #10` `#80` | |
| `INB` `DEB` | `ADDB #1` `SUBB #1` | |
| `TAB` `TBA` | `LDB AC` `LDA BP` | nomi tradizionali, se si preferiscono |
| `TAC` `TCA` | `LDC AC` `LDA CH` | |
| `NOT` | `EOR` su una word di tutti uno | serve la costante in scratchpad o ROM |

`FLG` esprime qualunque combinazione di set e clear su `C V Z I`; la tabella elenca solo le
abbreviazioni che il codice usa davvero.

---

## 5. Semantica delle flag

**`C` e `V` appartengono ad `AC`, alle compare e agli scorrimenti. `N` e `Z` le produce chiunque
abbia un risultato che il programma deve testare.** Nient'altro scrive in `F`, `FLG` a parte. Il
criterio non è quale registro l'operazione tocca, è cosa l'operazione serve a produrre:
un'operazione che scrive un registro dà tutte e quattro le flag solo se quel registro è `AC`;
un'operazione il cui unico prodotto sono le flag — le compare — le dà a prescindere dal
registro su cui lavora; `INC` e `DEC` in memoria danno `N` e `Z` perché altrimenti non ci
sarebbe modo di chiudere un loop su un contatore.

`BP` e `CH` sono l'eccezione a quest'ultimo punto, e non producono nemmeno `Z`: hanno i branch
che li leggono direttamente (§4.6).

Un'operazione che modifica `BP` o `CH` non tocca nessuna flag. Per testare quei due
registri ci sono le compare, che sono esplicite, oppure i branch
`BBZ`/`BBNZ`/`BCHZ`/`BCHNZ`, che leggono il registro senza passare da `F` (§4.6).

Nessuna operazione, di nessun tipo, prende `C` in ingresso.

L'ALU è a 8 bit (§8), quindi le operazioni a 16 bit sono due passate, low poi high.

**Destinazione `AC`.**

- `C` = carry uscente dalla passata high, cioè dal bit 15.
- `V` = overflow signed della passata high.
- `N` = bit 15 del risultato, un filo che esce dalla passata high.
- `Z` = AND degli zero-detect delle due passate; per i trasferimenti, lo zero del valore
  trasferito.
- `SUB` somma il complemento con `C_in = 1`, quindi `C = 1` significa "nessun
  prestito", cioè `AC ≥ operando` in unsigned.
- `ADD` e `SUB` aggiornano `C V N Z`, in qualunque forma.
- `LDA`, `AND`, `ORA`, `EOR` aggiornano `N` e `Z`, forme registro comprese. Con loro va
  letta `TST`, che produce le stesse due flag senza
  scrivere `AC`. `N` è il bit 15 del valore che finisce in `AC`, quindi è disponibile senza
  aritmetica e rende testabile il segno di un operando appena caricato. Due casi in cui
  è noto a priori: dopo `LDA CH` vale 0 perché il valore è zero-esteso, e dopo `AND #k` o
  `TST #k` vale 0 perché l'immediato zero-esteso azzera il byte alto (§4.1).
- `ROL`/`ROR` aggiornano `C`, `N` e `Z`, lasciano `V`.

**Operazioni il cui unico prodotto sono le flag.**

Compare — `CMP`, `CMPB`, `CMPC`:

- Aggiornano `C V N Z` con la semantica di una sottrazione di cui si scarta il risultato:
  `C = 1` significa `registro ≥ operando` in unsigned, `N ⊕ V = 0` la stessa cosa in
  signed, `Z = 1` l'uguaglianza.
- Larghezza: 16 bit per le famiglie `CMP` e `CMPB`, 8 bit per `CMPC`.
- Sono il solo punto in cui `BP` e `CH` scrivono in `F`, e si vede nel codice: `SUBB`
  seguito da `BCS` non testa niente di sensato.

Scorrimenti — `ROL`, `ROR`, `ASL`, `LSR`, `ASR` su `AC`, `ASLC` e `LSRC` su `CH`:

- Aggiornano `C`, `N` e `Z`, e lasciano `V`.
- `ASLC` e `LSRC` sono l'unica eccezione alla regola che `CH` non scrive `C`, e la ragione è che **il
  bit che cade fuori è il risultato dell'operazione**, non un effetto collaterale: uno scorrimento il
  cui carry uscente non è visibile serve solo a dividere per due, e `CH` non ha un `TST` con cui
  esaminare il bit prima di perderlo. Il costo è che uno scorrimento su `CH` rompe una catena di
  carry in corso, a differenza dell'aritmetica su `CH`.

Memoria — `INC`, `DEC`, `INCC`, `DECC`:

- Aggiornano `N` e `Z` sul valore scritto, lasciano `C` e `V`.
- Larghezza secondo il mnemonico, non secondo l'operando: `INC` è a 16 bit, `INCC` a 8.

Test — `TST`:

- Aggiornano `N` e `Z` come un `AND` di cui si scarta il risultato, e lasciano `C` e `V`
  intatte, esattamente come le logiche che scrivono `AC`.
- `Z = 1` significa che nessun bit della maschera è a uno nell'operando.
- Esistono solo su `AC`: `BP` e `CH` non hanno logiche, quindi non hanno test mascherati.
  Su di loro il test contro zero è `BBZ`/`BCHZ`, che non passa dalle flag (§4.6).

**Destinazione `BP` o `CH`** — `LDB`, `STB` a parte, tutte le forme di `LDB`, `ADDB`,
`SUBB`, `LDC`, `ADDC`, `SUBC`, più `DJNZ`.

- Non scrivono nessuna flag: `C`, `V`, `N` e `Z` restano quelle che erano.
- Il carry fra la passata low e la passata high di un'operazione a 16 bit su `BP` è
  interno all'ALU ed esiste eccome, altrimenti la somma non funzionerebbe; quello che non
  avviene è la sua **scrittura** in `F`. Stessa cosa per il `C_in = 1` con cui `SUBB`
  somma il complemento: interno, non prelevato da `F`.

**Nessuna flag, per altri motivi.**

- `STA`, `STB`, `STC`, `JMP`, `JSR`, `RET`, `NOP` non producono
  risultati.
- `LDA #k` e `LDC #k` caricano una costante: le flag sarebbero note a tempo di
  assemblaggio, e scriverle non porterebbe informazione.

La conseguenza pratica è l'ortogonalità: lo stato `C V N Z` prodotto da un confronto su
`AC` sopravvive a qualunque quantità di aggiornamenti di puntatori e contatori messa in
mezzo, e la futura catena di carry della multi-precisione attraverserà intatta il codice
di indirizzamento. Non ci sono eccezioni da ricordare: se l'istruzione non nomina `AC` e
non è una compare, non tocca `F`.

Il wraparound di `BP` non è osservabile: `ADDB` non produce `C`, e una `CMPB` successiva
confronta il valore già wrappato. Serve un limite tenuto in memoria e testato prima o
dopo, non un controllo a posteriori sull'operazione.

---

## 6. `FLG imm8`

```
imm8 = [ set[3:0] | clr[3:0] ]     con bit order {I, Z, V, C} = {3, 2, 1, 0}
F[3:0] ← (F[3:0] | imm8[7:4]) & ~imm8[3:0]
```

`clr` è applicato dopo `set`, quindi in caso di conflitto vince la clear, e la codifica
con entrambi i bit a uno è da considerarsi riservata.

`F[7:4]` non è raggiungibile: la maschera è nell'hardware, non nell'assemblatore. Restano
quindi fuori portata `N` e `SP` (§1.1).

---

## 7. Interrupt

Ingressi: `SWI` come istruzione, `IRQ1` dal timer con priorità alta, `IRQ2`.
`IRQ1` e `IRQ2` sono campionati al confine di istruzione, con latch per sorgente.

Accettazione, con `I = 1` e richiesta pendente, in sequenza:

1. `push F` sullo slot `SP` come word `0x00 ‖ F`, `SP ← SP+1`
2. `push PC_next` sullo slot `SP`, `SP ← SP+1`
3. `I ← 0`
4. `PC ← M16[vettore]`

La copia di `F` è catturata prima del passo 3, quindi contiene `I = 1`, ed è la `F`
completa: il campo `SP` che vi finisce è quello precedente alle push, cioè `s`.

`RTI`, in sequenza:

1. `SP ← SP-1`, `PC ← M16[0x0040 + (SP << 1)]`
2. `SP ← SP-1`, `F ← M8[0x0040 + (SP << 1)]`

Il byte alto dello slot di `F` viene scartato in lettura, non verificato. Il byte basso è
caricato **intero**, campo `SP` compreso, così non serve nessuna maschera sul percorso di
scrittura di `F` né write-enable per bit. Il valore ricaricato coincide con quello
prodotto dal decremento del passo 2, perché la copia salvata conteneva `SP = s`; il
decremento serve comunque a generare l'indirizzo dello slot e viene poi sovrascritto con
lo stesso numero.

Il caricamento senza maschera ha una conseguenza: `SP` diventa scrivibile da software per
via indiretta, perché gli slot di stack sono normale memoria e ci si scrive con `STA`. Un
`RTI` su uno slot fabbricato imposta `SP` a piacere. Va letto in due modi opposti:

- è l'unico modo per risincronizzare `SP` dopo un overflow o per implementare un cambio di
  contesto, senza aggiungere istruzioni all'ISA;
- ma una scrittura fuori controllo nell'area di stack non corrompe soltanto un indirizzo
  di ritorno, corrompe anche lo stack pointer. Non c'è contenimento del danno.

`RTI` non ha bisogno di un `SEI` implicito: `I = 1` è già nella copia salvata.

Non rientranza: `I ← 0` all'ingresso maschera entrambe le `IRQ`, che restano pendenti nei
latch e vengono servite dopo l'`RTI`, in ordine di priorità. Un `SWI` eseguito dentro un
handler bypasserebbe il meccanismo, consumando altri 2 slot e allungando la catena di
ritorno: è vietato per convenzione, non dall'hardware. Il prezzo del mascheramento è la
latenza, perché un handler lungo ritarda il timer di `IRQ1` di tutta la propria durata.

Reset: `SP ← 0`, `F ← 0` quindi `I = 0`, azzeramento della scratchpad,
`PC ← M16[0xFFF8]`. `AC`, `BP` e `CH` sono indefiniti.

---

## 8. Vincoli di datapath impliciti

Dalla specifica dei bus discendono alcuni obblighi che l'ISA rispetta.

- **`MAR`, 16 bit**, si carica intero o non si carica, e la sua uscita va **esclusivamente**
  ad `A[15:0]`: non rientra nella CPU e non è leggibile da nessuna istruzione. È un
  contatore, e l'incremento serve per il fetch sequenziale, per il secondo byte degli
  accessi a 16 bit e per il secondo byte dello slot di stack.
- **Il bus indirizzi interno sono due linee da 8 bit**, basso e alto, mai incrociate. Le
  pilotano `ACL`/`ACH`, `BPL`/`BPH`, `PCL`/`PCH` sulla rispettiva metà, il generatore di
  indirizzo di stack, il campo `D` zero-esteso, e — per la sola metà bassa — `T`. Si
  ricongiungono in un solo punto, l'ingresso di `MAR`, che è anche l'unico consumatore a
  16 bit della macchina.
- **I registri a 16 bit sono coppie di metà a 8 bit indipendenti**: `ACH`/`ACL`,
  `BPH`/`BPL`, `PCH`/`PCL`. Ogni metà pilota il bus operando `A`, legge la rete risultato
  `R` e pilota la propria metà del bus indirizzi, tutto per conto proprio. Un registro a
  16 bit in questa macchina è quindi due byte che condividono un nome e una catena di
  carry, non un registro largo. Lo zero-detect di `BP` è l'unico elemento a cavallo delle
  due metà, con 16 ingressi.
- **`PC` è una coppia di contatori a 8 bit concatenati**, `PCL` che avanza e `PCH` che
  incrementa sul suo carry-out. Serve perché `MAR` non rientra nella CPU: non esiste un
  `PC ← MAR` a fine istruzione, e l'alternativa sarebbe far passare ogni incremento dalle
  due passate dell'ALU, cioè due cicli interni per ogni byte prelevato.
- **Tre percorsi interni a 8 bit**, non uno. L'ALU è condivisa da tutti e tre i registri
  architetturali, quindi nessun operando può essere cablato a un suo ingresso.
  - `A` è pilotato dalle sei metà dei registri a 16 bit, da `CH`, da `F` e da un driver di
    costante a due soli valori, `0x00` e `0xFF`. È il bus della metà che l'istruzione sta
    leggendo, e ha un solo driver per ciclo. La costante serve a `INC` e `DEC` (§4.5), che
    sono `0x00 + operando` con carry-in a 1 e `0xFF + operando` con carry-in a 0: nessuna
    funzione nuova nell'ALU, otto linee pilotate da un bit di decodifica. Lo stesso driver
    serve l'estensione di segno dei salti relativi: nella passata alta la costante è scelta
    dal **bit 7 dello spiazzamento latchato in `DI`**, non dalla decodifica, ed è l'unico
    punto in cui un bit del dato pilota un mux del datapath. Senza questo, i branch relativi
    richiederebbero un percorso di estensione dedicato.
  - `B` è pilotato dalla porta di lettura della scratchpad, da `DI` e dalla costante zero.
    È il bus dell'operando che arriva dalla memoria o dal flusso di istruzioni; la costante
    zero serve per la passata alta degli immediati zero-estesi. Il complemento per la
    sottrazione sta dentro l'ALU, come inversione di `B` più carry-in.
  - `R` porta l'uscita dell'ALU alle sei metà, a `CH`, `F`, `T`, `DO`, alla porta di
    scrittura della scratchpad e alla metà alta del bus indirizzi. Ha un solo driver,
    quindi è una rete di fan-out e non un bus contesto.
  Ne segue che l'ALU è il solo elemento a 8 bit del datapath e che **ogni** trasferimento
  ci passa attraverso, anche quando non c'è niente da calcolare: `LDC` è un pass-through di
  `B` verso `R`, `STC` un pass-through di `A`. Ne segue anche che un trasferimento fra
  registri a 16 bit costa due passate — `TAB` è `ACL` verso `BPL` e poi `ACH` verso `BPH` —
  e che gli scambi non esistono, perché richiederebbero due driver su `A` nello stesso
  ciclo.
  Il write-through della scratchpad invece è quasi gratis: la scrittura in scratchpad e il
  caricamento di `DO` prendono lo stesso valore da `R` nello stesso ciclo, quindi sono due
  load enable e non due trasferimenti.
- **`DO`, 8 bit, registro**, unica sorgente di `D[7:0]` in uscita: si carica da `R`, e ogni
  scrittura costa un ciclo di caricamento `DO` prima del ciclo di bus.
- **`DI`, 8 bit, solo latch**, pilota il bus `B`: il dato letto va consumato prima del
  ciclo di bus successivo.
- **`T`, 8 bit, registro temporaneo**, non visibile all'ISA, serve a un caso solo:
  `MAR`. Essendo `MAR` l'unico caricamento atomico a 16 bit, il byte basso va parcheggiato
  mentre l'ALU calcola quello alto, e all'istante del caricamento la metà bassa del bus
  indirizzi viene da `T` e quella alta da `R`. Tutti gli altri valori a 16 bit — un `AC`
  caricato da memoria, un `BP` sommato, un `PC` che riceve un target — non ne hanno bisogno,
  perché le due metà leggono `R` in due cicli distinti.
  Serve quindi per la formazione dell'`EA` nei modi flex `01`/`10`/`11` e per il byte basso
  degli indirizzi assoluti presi dal flusso di istruzioni. Non costa cicli, solo un
  registro. Non va salvato sugli interrupt, accettati al confine di istruzione, dove `T` è
  morto.
- **Uno shifter di un bit** in coda all'ALU, con un mux a tre vie sul bit che entra nella
  posizione liberata: `F.C` per `ROL`/`ROR`, zero per `ASL`/`LSR`/`ASLC`/`LSRC`, il bit di
  segno per `ASR`. È l'unica differenza fra i sette scorrimenti, e il bit che esce va nel
  carry interno e poi in `F.C`.
  Su un valore a 16 bit la direzione decide l'ordine delle passate: **gli scorrimenti a
  destra vanno passata alta prima**, perché il bit che esce dal byte alto entra in quello
  basso, mentre `ROL` e `ASL` vanno bassa prima. È l'unico caso in cui il sequencer inverte
  l'ordine, e il carry interno fa da tramite nelle due direzioni.
- **ALU a 8 bit** con carry chain fra le due passate, coerente con il bus dati esterno a
  8 bit che comunque serializza gli accessi. Il carry fra passate è un registro interno,
  distinto da `F.C`, e insieme a lui serve un bit che ricordi lo zero della passata bassa,
  perché `Z` a 16 bit è l'AND dei due.
- **`SPA`, 6 bit**, registro di indirizzo della scratchpad con incrementer modulo 64. Si
  carica dal campo `D` del byte flex e avanza per il secondo byte degli accessi a 16 bit.
  Il wrap modulo 64 è qui, mentre `MAR` — che negli stessi accessi in scrittura deve
  emettere gli indirizzi verso la RAM esterna — non wrappa: è la ragione per cui `D = 63`
  a 16 bit è riservato (§2.2).
- **Commit delle flag**: il load enable di `F` si attiva solo per le operazioni con
  destinazione `AC`, per le compare, per i test e per `FLG` (§5). Non c'è abilitazione per
  sottoinsiemi di flag legata al registro: o si scrive il gruppo o non si scrive.
- **Due zero-detect combinatori** sulle uscite di `CH` e della coppia `BP`, cablati nel mux
  delle condizioni di branch (§4.6).
- **L'operando implicito `(BP)` non calcola nessun indirizzo**: `MAR` si carica dalle due
  metà di `BP` che pilotano le rispettive metà del bus indirizzi, in un ciclo e senza
  passate di ALU. È tutto il vantaggio delle forme a un byte di §4.1: il modo flex `01`
  spende due passate per sommare `BP` a `M16[SPA]` e caricare `MAR` dalla coppia `{R, T}`.
- **Il modo flex `00` non calcola nessun indirizzo**: l'`EA` è il campo `D`, che va in
  `SPA` per interconnessione. In lettura non carica nemmeno `MAR`, perché la scratchpad
  risponde internamente; in scrittura `MAR` riceve `D` zero-esteso dal bus indirizzi.
- La scratchpad ha una porta di lettura interna indipendente dal bus esterno, altrimenti i
  modi flex non avrebbero il vantaggio dichiarato.

### 8.1 Modello di temporizzazione e costi

**Un ciclo macchina fa una cosa sola**: o un accesso al bus esterno, o una passata di ALU, o un
trasferimento sul bus interno degli indirizzi. Non c'è sovrapposizione fra prelievo ed esecuzione.
È il modello del 6809, e rende i conteggi riproducibili: il rapporto fra ciclo macchina e clock è
uno a uno.

Ne segue la regola di conteggio, applicabile a mano su qualunque istruzione:

| Componente | Cicli |
|---|---|
| prelievo | uno per byte di istruzione |
| lettura o scrittura esterna | uno per byte |
| caricamento di `DO` prima di una scrittura | uno |
| passata di ALU | una per byte di risultato |
| formazione dell'`EA` nei modi `01`/`10`/`11` | due, sono due passate di ALU |
| lettura di scratchpad | zero, la porta è interna |
| salto preso | due, una passata per metà del `PC` |

Il salto usa il driver di costante `0x00`/`0xFF` sul bus `A` (§4.5) per estendere il segno dello
spiazzamento: la passata alta somma `0xFF` quando il bit 7 dello spiazzamento è uno. La costante
che serviva a `INC` e `DEC` è la stessa che rende possibili i branch relativi, ed è l'unico punto
dell'ISA in cui un valore viene esteso in segno.

La tabella è generata da queste regole, non compilata a mano: le stesse regole sono codificate in
`rscpu-toolchain/sim.py`, che conta i cicli mentre esegue il programma.

| Istruzione | Cicli |
|---|---|
| branch non preso | 2, preso 4 |
| `NOP` | 1 |
| `LDC AC`, `TBC` | 2 |
| `ASLC`, `LSRC` | 2 |
| `JMP BP`, `LDB AC`, `LDA BP`, `LDA CH`, `TCB` | 3 |
| `ROL`, `ROR`, `ASL`, `LSR`, `ASR`, `NOT`, `NEG` | 3 |
| `PHA`, `PLA`, `PHB`, `PLB` | 6 |
| `LDC`/`STC` modo `DIR` | 3 |
| `LDC (BP)`, `STC (BP)`, `STZC (BP)` | 4 |
| `LDA`, `CMP`, `ADD`, `SUB` modo `DIR` | 4 |
| `ADDB`, `SUBB`, `CMPB` modo `DIR` | 4 |
| `INCC`, `DECC` modo `DIR` | 4 |
| `LDA (BP)`, `STA (BP)`, `STZ (BP)` | 5 |
| `LDA #k16`, `LDB #k16`, `JMP addr` | 5 |
| `STA`, `INC`, `DEC` modo `DIR` | 6 |
| `LDC` indicizzata, `STC`/`STZC` indicizzate | 6 |
| `RET` | 6 |
| `INCC`, `DECC` indicizzate | 7 |
| `LDA`, `ADD`, `STA` modo `BPD`/`P0`/`P2` | 8 |
| `JSR BP` | 8 |
| `RTI` | 9 |
| `LDC addr`, `STC addr` | 7 |
| `LDA addr`, `STA addr` | 9 |
| `JSR addr` | 10 |
| `SWI` | 15 |

Sono limiti inferiori con il modello dichiarato: un control unit più aggressivo può sovrapporre il
caricamento di `DO` alla passata che lo produce, o l'incremento di `MAR` al ciclo di accesso, e
recuperare un ciclo qua e là.

Misure sui tre cicli caldi, prese eseguendo il programma di test:

| | Cicli macchina | Accessi al bus | Istruzioni |
|---|---|---|---|
| crivello, per flag cancellato | 18 | 9 | 4 |
| `find_treasure`, un giro | 42 | 27 | 12 |
| `bin2dec`, un giro di divisione | 11 | 6 | 3 |

**Il bus resta libero circa metà del tempo.** Nel ciclo interno del crivello sono 9 accessi su
18 cicli, perché le passate di ALU sulla scratchpad non escono. Con memoria della stessa velocità
del clock si può salire di frequenza, o dare gli slot liberi a un DMA — purché non tocchi
`0x0000–0x003F`, che è privata della CPU (§2.2).

## 9. Esempio: memcpy di N byte

```asm
; M16[4] = src, M16[6] = dst, BP = 0, CH = N (N = 0 significa 256)
loop:   LDC   (4),BP        ; 4E 44   → CH ← M8[BP + M16[4]]
        STC   (6),BP        ; 4F 46   → M8[BP + M16[6]] ← CH
        ADDB  #1            ; 98 01
        DJNZ  loop          ; 9E ..
```

8 byte, 10 cicli di bus per iterazione, nessun puntatore riscritto in memoria: le due word
di base restano ferme e l'unica cosa che si muove è `BP`. È il caso d'uso per cui il modo
`01` esiste.

L'`ADDB #1` è il punto dove si misura quanto valga un `INB` come opcode implicito: 1 byte e
1 ciclo invece di 2 e 2, cioè il 20% dell'iterazione. Ed è il caso più favorevole possibile,
perché il corpo è di due sole istruzioni; con del lavoro vero dentro il rapporto crolla.

La variante che libera `BP` usa i modi `10`/`11` — `LDC (0),0` e `STC (2),0` — ma deve
incrementare le due basi in scratchpad, e senza un `INC` in memoria sono `LDA 0` / `ADD #1` /
`STA 0` per ciascuna, cioè 6 istruzioni in più per iterazione. Serve quando `BP` è già
occupato da un'altra scansione.

Se `dst` cade sotto `0x0040` la `STC` attiva lo snoop e aggiorna la scratchpad (§2.2), quindi
la copia resta visibile alla forma diretta.

---

## 10. Punti aperti

1. **Overflow di stack non rilevabile.** `SP` wrappa e sovrascrive lo slot 0, cioè l'indirizzo di
   ritorno più esterno: si manifesta come un ritorno in un punto plausibile ma sbagliato. Con `SP`
   fuori da `F` (§1.1) restano **tre bit liberi nel byte**, quindi un flag
   appiccicoso `SO` è ora disponibile a costo di un bit e di un OR sul wrap del contatore. È la voce
   più economica di questa lista e non l'ho ancora fatta.
2. **Confronti signed a 8 bit su `CH`.** `CMPC` produce `N` e `V` di un'operazione a 8 bit, quindi
   `BLT`/`BGE` funzionano anche su `CH`, ma solo se il generatore di `N` e `V` prende il bit 7 quando la
   passata è singola. È una condizione sul mux dell'ALU, non un dubbio di ISA, e va verificata in
   implementazione.
3. **Endianness.** Little-endian è scelto per il vincolo su `DI`, che è un latch e non un registro: il
   byte basso entra in `T` o nella passata low dell'ALU senza attendere. Big-endian invertirebbe
   l'ordine di formazione di ogni quantità a 16 bit senza guadagnare niente.
4. **Ruolo di `CH`.** Non era specificato, e qui è un registro a 8 bit indipendente: trasferimenti
   byte, contatore di loop, aritmetica a 8 bit propria. L'alternativa era trattarlo come metà di `AC`,
   che cambierebbe il significato di `LDC`/`STC` e renderebbe `LDA CH` e `LDC AC` operazioni di
   composizione invece che di conversione.
5. **`ADC` e `SBC` solo su `AC`.** Le catene a byte multi-precisione richiederebbero le varianti su
   `CH`, che non ci sono. Resta anche la collisione di nome fra `ADC` e `ADDC`, a una lettera di
   distanza e con significati diversi.
6. **Condizioni composte.** Resta un codice `cc` libero e i candidati sono due, `≤` signed e `≤`
   unsigned, che oggi costano due branch ciascuno. Ci sta uno solo dei due.
7. **Estensione di segno da `CH` verso `AC`.** `LDA CH` zero-estende, quindi un byte signed va esteso
   con una maschera e un salto. In hardware sarebbe un opcode implicito che usa il driver di costante
   `0xFF` selezionato dal bit 7 di `CH`, esattamente come fanno i branch con lo spiazzamento: gratis
   nel datapath, un byte nella classe implicita.
8. **Caricamento indicizzato che sostituisce l'indice.** Un `LDC (d),BP` che scrive anche `BP` col dato
   letto: è l'ultimo divario col 6809, che lo fa in una istruzione con `LDB B,X`. Richiede una forma
   con doppia destinazione, che l'ISA non ha in nessun altro punto, ed è la voce più invasiva.
9. **Post-incremento come opcode dedicati.** `LDC+`, `STC+`, `STZC+`: il campo modo è pieno a 2 bit ma
   lo spazio opcode no. Vale il 4,8% di cicli stimato, il 9,6% con un incrementer su `BP`.

---

## 11. Mappa opcode

Ordinata per numero, per chi scrive il decoder o il disassemblatore. La lunghezza
dell'istruzione è nei due bit alti dell'opcode (§3), quindi non è ripetuta.

Classe `00` — 1 byte, `0x00–0x3F`, libera da `1F`:

| | | | |
|---|---|---|---|
| 00 `NOP` | 01 `RET` | 02 `RTI` | 03 `SWI` |
| 04 `JMP BP` | 05 `JSR BP` | 06 `LDB AC` | 07 `LDA BP` |
| 08 `LDA CH` | 09 `LDC AC` | 0A `ROL` | 0B `ROR` |
| 0C `LDA (BP)` | 0D `STA (BP)` | 0E `LDC (BP)` | 0F `STC (BP)` |
| 10 `TCB` | 11 `TBC` | 12 `STZ (BP)` | 13 `STZC (BP)` |
| 14 `ASL` | 15 `LSR` | 16 `ASR` | 17 `ASLC` |
| 18 `LSRC` | 19 `PHA` | 1A `PLA` | 1B `PHB` |
| 1C `PLB` | 1D `NOT` | 1E `NEG` | |

Classe `01` — 2 byte, opcode + byte flex, `0x40–0x7F`, libera da `5D`:

| | | | |
|---|---|---|---|
| 40 `LDA` | 41 `STA` | 42 `ADD` | 43 `SUB` |
| 44 `CMP` | 45 `AND` | 46 `ORA` | 47 `EOR` |
| 48 `TST` | 49 `LDB` | 4A `STB` | 4B `ADDB` |
| 4C `SUBB` | 4D `CMPB` | 4E `LDC` | 4F `STC` |
| 50 `ADDC` | 51 `SUBC` | 52 `CMPC` | 53 `INC` |
| 54 `DEC` | 55 `INCC` | 56 `DECC` | 57 `STZ` |
| 58 `STZC` | 59 `ADC` | 5A `SBC` | 5B `DNZ` |
| 5C `DNZC` | | | |

Classe `10` — 2 byte, opcode + byte semplice, `0x80–0xBF`, libera da `A5`:

| | | | |
|---|---|---|---|
| 80–8F `BR<cc>` | 90 `LDA #k` | 91 `ADD #k` | 92 `SUB #k` |
| 93 `CMP #k` | 94 `AND #k` | 95 `ORA #k` | 96 `EOR #k` |
| 97 `TST #k` | 98 `ADDB #k` | 99 `SUBB #k` | 9A `CMPB #k` |
| 9B `LDC #k` | 9C `ADDC #k` | 9D `CMPC #k` | 9E `DJNZ` |
| 9F `FLG` | A0 `ADC #k` | A1 `SBC #k` | A2 `ANDC #k` |
| A3 `ORC #k` | A4 `EORC #k` | | |

Classe `11` — 3 byte, `0xC0–0xFF`, libera da `C8`:

| | | | |
|---|---|---|---|
| C0 `LDA addr` | C1 `STA addr` | C2 `LDA #k16` | C3 `JMP addr` |
| C4 `JSR addr` | C5 `LDB #k16` | C6 `LDC addr` | C7 `STC addr` |

---

## 12. ABI

Questa sezione è una convenzione software, non hardware: la macchina non la impone, ma senza
di essa due routine scritte in momenti diversi si distruggono le variabili a vicenda.

### 12.1 Cosa vincola le scelte

Tre proprietà della macchina decidono quasi tutto.

**Lo stack contiene solo indirizzi di ritorno** (§2.3). Non esiste push né pop di dati, quindi
non esiste il concetto di registro salvato dal chiamato: una funzione non ha nessun posto dove
metterlo. Ogni chiamata è un clobber completo di `AC`, `BP`, `CH` e delle flag, e il chiamante
deve aver messo altrove quello che gli serve dopo.

**Non c'è indirizzamento relativo a un frame.** La scratchpad si indirizza con un campo a
6 bit costante nell'istruzione; niente frame pointer, niente offset calcolato. Le variabili
locali sono quindi **allocate staticamente**, e da questo segue che **la ricorsione non è
supportata**: due attivazioni della stessa funzione condividerebbero le stesse locazioni.

**La scratchpad è 64 byte e serve a tutti.** È il register file, e va partizionata fra le
funzioni. Due funzioni possono condividere gli stessi slot solo se non possono trovarsi
attive contemporaneamente, cioè se non esiste un cammino nel grafo delle chiamate che le
contenga entrambe. È l'allocazione a overlay dei compilatori per 8051, e qui non è
un'ottimizzazione ma l'unico modo di far stare il programma.

### 12.2 Partizione della scratchpad

| Slot | Uso | Proprietà |
|------|-----|-----------|
| 0–1 | puntatore `P0`, modo flex `10` | volatile, il chiamato lo imposta come vuole |
| 2–3 | puntatore `P2`, modo flex `11` | volatile |
| 4–11 | area argomenti e valori di ritorno | del chiamante, volatile attraverso la chiamata |
| 12–51 | locali statici delle funzioni | assegnate per funzione, overlay sul grafo |
| 52–59 | locali degli handler di interrupt | mai sovrapposte a nient'altro |
| 60–63 | riservati | 63 è comunque inutilizzabile a 16 bit (§2.2) |

Gli handler hanno una regione loro perché possono interrompere qualunque punto: se
condividessero uno slot con il codice utente lo corromperebbero in modo non riproducibile. Per
lo stesso motivo un handler non può usare l'area argomenti, e non può chiamare funzioni che la
usano.

### 12.3 Passaggio di argomenti e ritorno

Prima i registri, poi la memoria. Assegnazione posizionale e meccanica:

| | Destinazione |
|---|---|
| primo argomento a 16 bit o puntatore | `AC` |
| secondo argomento a 16 bit o puntatore | `BP` |
| primo argomento a 8 bit | `CH` |
| tutti gli altri | area 4–11, in ordine |
| valore di ritorno singolo | `AC`, zero-esteso se byte |
| valori di ritorno multipli | area 4–11 |

**Il chiamato ridistribuisce.** Se gli serve il puntatore in `M16[0]` per il modo `10`, ci fa
lui una `STA 0` all'ingresso; se gli serve `BP` per il modo `01`, ci si tiene l'argomento che è
già lì oppure lo libera con `TBA` più `STA`. Il chiamante non deve sapere niente di come il
chiamato indirizza.

La regola opposta — il chiamante deposita il puntatore direttamente in `M16[0]` perché è lì
che il modo `10` lo cerca — sembra risparmiare una copia e invece la moltiplica: la paga ogni
sito di chiamata, 2 byte e 2 cicli di scrittura a testa, mentre nel chiamato si paga una volta
sola e solo se serve davvero. Con due chiamanti è già in perdita, e se il chiamato non indirizza
niente è spesa a vuoto.

`BP` è un registro argomento a pieno titolo, e lo è proprio perché il chiamato lo vuole per il
modo `01`: un indice o un puntatore da scorrere arriva già dove va usato. Caricarlo costa `TAB`,
1 byte e 1 ciclo, contro i 4 cicli di una `STA` nell'area argomenti.

### 12.4 Quando conviene deviare

L'area argomenti non è sempre la scelta peggiore, e per un motivo che dipende da questa
macchina: un argomento che il chiamato usa come **operando in memoria** e non come valore in
registro è meglio in 4–11, perché il modo `00` lo legge con zero cicli di bus e la `STA` del
chiamante è l'unico costo. Il comparando di un `CMPB` in un loop è l'esempio tipico: passarlo in
`BP` costringerebbe il chiamato a spostarlo in memoria per poterlo confrontare.

L'ABI resta la regola meccanica di §12.3; una routine può documentare una convenzione propria
quando il profilo la giustifica, purché la dichiari nel suo commento d'intestazione.

### 12.5 Sequenza di chiamata

```asm
; chiamante: r = find_treasure(path, start)
        LDA   #path         ; puntatore nel primo registro argomento
        LDC   start         ; byte nel registro byte
        JSR   find_treasure
        STA   r             ; il risultato è in AC e va salvato subito:
                            ; la prossima chiamata lo distrugge

; chiamato: si porta il puntatore dove gli serve, una volta sola
find_treasure:
        STA   0             ; ora (0),BP e (0),n indirizzano path
        ...
```

Il chiamato non salva niente e non ripristina niente. Se ha bisogno di un argomento dopo una
chiamata annidata, se lo copia in una locale propria prima di farla.

### 12.6 Budget di stack

Una chiamata costa uno slot, un evento di interrupt due, e vale `d + 2 + h ≤ 16` (§2.3). L'ABI
non aggiunge niente perché non spinge dati: la profondità è puramente la profondità di
annidamento.

### 12.7 Se serve la ricorsione

Va costruita a mano: un puntatore di frame software in `M16[2]`, i locali indirizzati con il
modo `11` come `(2),n`, e il frame precedente salvato dentro il frame corrente. I limiti sono
due e vanno accettati: un frame non può superare 64 byte, perché l'offset del modo `11` è a
6 bit, e ogni accesso a una locale costa un ciclo di bus in più rispetto alla scratchpad,
perché il frame sta in RAM esterna. Non è una funzione dell'ISA, è un pattern.

### 12.8 Costo misurato della conformità

Le tre routine di `rscpu-toolchain/boot.s` sono tutte conformi. Il passaggio dalla versione con
allocazione libera, misurato:

| Routine | prima | dopo | |
|---|---|---|---|
| `bin2dec` | 29 byte | 29 byte | le cifre passano da 16–18 a 4–6, cambiano i numeri e basta |
| `find_treasure` | 43 byte | 40 byte | la `STA 0` passa al chiamato, e `TCB` toglie l'idioma byte-verso-indice |
| `sieve` | 65 byte | 79 byte | argomenti in registro, più il puntatore assoluto che `(BP)` richiede |
| `reset`, chiamante | 66 byte | 62 byte | non prepara più gli argomenti in scratchpad |

Netto sul programma: +6 byte su 274. Su `find_treasure` la copia del puntatore è a somma zero fra
chiamante e chiamato — con più di un chiamante il chiamato è in vantaggio — e i 5 byte guadagnati
vengono da `TCB`.

`sieve` è il caso interessante, ed è quello previsto da §12.4: **entrambi i suoi argomenti sono
operandi in memoria**, non valori da consumare in un registro. La base dell'array serve al modo
`01`, il limite serve come comparando di `CMPB`, quindi arrivare in `AC` e `BP` costa una `STA` e
una `STB` all'ingresso — 4 byte — più i 2 della `LDA` finale che porta il conteggio nel registro
di ritorno. Con gli argomenti passati direttamente in scratchpad quei 6 byte non ci sono, e la
deviazione documentata di §12.4 sarebbe legittima.

Uniformare comunque ha un vantaggio che i 6 byte non misurano: `sieve` diventa chiamabile da più
punti senza che ogni chiamante debba conoscere quali slot usa. La convenzione propria conviene
quando il chiamante è uno solo e il loop è caldo, che è esattamente il caso in cui §12.4 dice di
deviare.

---

## 13. Il BASIC come banco di prova

L'ISA basta a ospitare un interprete di classe Tiny BASIC, e non è una previsione: l'interprete
esiste, sta in `rscpu-toolchain/tinybasic/`, occupa **1660 byte** e passa 25 prove nel simulatore. Il
resoconto completo — dimensioni per parte, cicli, i bug incontrati e la classificazione delle
variabili — è in `rscpu-tinybasic.md`. Qui restano solo le conclusioni che riguardano l'ISA.

I sorgenti di verifica sono tre sondaggi in `rscpu-toolchain/basic-probe/` per le primitive
aritmetiche, più l'interprete completo.

### 13.1 Le primitive aritmetiche, misurate

| Primitiva | Byte | Cicli |
|---|---|---|
| moltiplicazione 16 × 16 → 32 | 44 | 1025 |
| moltiplicazione troncata a 16 bit | 31 | 665 |
| divisione 16 / 16 con resto | 37 | 783 |
| divisione in loco | 35 | 823 |
| conversione a decimale ASCII | 64 | — |

Il punto meno ovvio dell'ISA è qui: **nessuno scorrimento agisce sulla memoria**, quindi un valore a
32 bit si scorre una metà alla volta passando da `AC`, e la catena fra le due metà passa per `C`.
`ROL` che fa entrare `C` è quello che rende la cosa possibile: `ASL` sul basso poi `ROL` sull'alto è
uno scorrimento a 32 bit in memoria, e `ADD` più `ADC #0` è una somma a 32 bit.

Al BASIC serve il prodotto **troncato**, non quello a 32 bit, e costa 31 byte invece di 44: il
troncamento rende anche il segno irrilevante, perché il complemento a due del risultato basso è
corretto qualunque sia il segno degli operandi.

### 13.2 I vincoli che l'interprete ha dovuto rispettare

**Niente ricorsione** (§12.1). La discesa ricorsiva per le espressioni, che è il modo naturale di
scriverle, non è disponibile: l'interprete usa l'algoritmo a due stack in RAM, che non annida
chiamate e non ha limite di parentesi. È una scelta di architettura del software, da prendere
all'inizio.

**Quattordici livelli di chiamata** (§2.3). La catena più profonda dell'interprete ne usa sette, e
con 32 slot il margine è di tre volte. `GOSUB` del BASIC usa comunque uno stack proprio
in RAM, perché la sua profondità dipende dal programma dell'utente.

**Sessantaquattro byte di scratchpad.** È il vincolo che si è rivelato più stretto degli altri due.
L'interprete ne occupa 35, dopo aver spostato le variabili fredde in un blocco dietro un puntatore
(§2.2): sette word sono basi di modi indicizzati e non possono uscirne, il resto sta nel 95% degli
accessi. Tre dei quattro bug dell'interprete sono stati collisioni di slot, invisibili al compilatore
e visibili solo su un percorso di esecuzione.

### 13.3 Le lacune che l'uso ha rivelato

`LDC` e `STC` senza forma assoluta era la più fastidiosa, e l'interprete ci è inciampato nella prima
routine di I/O scritta. Ora esistono (`C6`, `C7`, 3 byte e 7 cicli). La regola pratica per scegliere
fra forma assoluta e slot puntatore: **assoluta per un accesso singolo, puntatore dal secondo in
poi**, perché `LDC (p),n` è 2 byte e 6 cicli contro 3 e 7.

`PHA` e `PLA` non c'erano, e la loro assenza aveva una conseguenza che non avevo previsto: **senza
push e pop non esiste un modo di conservare `AC` attraverso una chiamata**, quindi ogni routine che
ne ha bisogno si inventa una variabile in memoria, e quella variabile diventa un argomento nascosto
che nessun altro può riusare. È così che una base persistente è finita a fare due lavori e ha
prodotto un bug. Con 8 slot di stack non erano proponibili; con 16 sì.

`NOT` era promesso nella tabella degli alias come `EOR` contro una word di tutti uno, **senza che
quella word fosse mai stata allocata**. Ora è un opcode, e non serve nessuna costante: il driver sul
bus `A` c'era già.

Resta aperta l'estensione di segno da `CH` verso `AC` (§10.7), che nell'interprete non è mai servita
perché cifre e caratteri sono senza segno.

### 13.4 Un secondo registro byte: quanto varrebbe

La domanda è stata posta come "un `DT` gestito come `CH`, che si muove solo da e verso `AC`". La
risposta misurata sull'interprete BASIC è: **poco, e per una ragione che non riguarda il numero di
registri.**

Dove un secondo registro byte servirebbe, cercato nel codice e non immaginato, sono due casi.

**Contatori di loop che convivono con un dato in `CH`.** `putnum` tiene il conteggio delle cifre in
memoria perché `CH` ha la cifra; `udiv` tiene il contatore delle passate in memoria perché `CH` serve
altrove. Con `DT` sarebbero registri, e un `DJNZ` su registro sostituirebbe `DECC` più `BNE`. Costo
attuale di quei contatori, misurato: **0,34% dei cicli**. È il caso che il conflitto strutturale di
`DJNZ` descriveva, ed è reale ma piccolo.

**Confronti byte contro byte.** Tre punti dell'interprete salvano `CH` in memoria solo per
confrontarlo con un altro byte: `match` col carattere atteso, `st_next` con la variabile del `FOR`,
`st_run` col codice di esito. In `match`, che da solo è il 14,7% del programma, quel salvataggio e il
confronto valgono **1,57%**.

**Ma `DT` come descritto non risolve il secondo caso**, e questo è il punto. `CMPC` confronta `CH` con
un operando in **memoria**, e non esiste una forma registro-registro: il bus `A` lo pilotano i
registri, il bus `B` la memoria (§8). Due registri come operandi della stessa operazione sono
impossibili per costruzione, non per dimenticanza. Un `DT` che si muove solo da e verso `AC` finirebbe
in memoria ogni volta che lo si vuole confrontare con `CH`, esattamente come oggi.

Per far valere il secondo caso `DT` dovrebbe stare sul **bus `B`**, non sul bus `A`: allora `CMPC DT`
e `ADDC DT` funzionerebbero, e sarebbe un registro operando, non un secondo accumulatore byte. È una
scelta di datapath diversa da quella proposta, e cambierebbe la simmetria dell'ISA: `DT` sarebbe l'unico
registro leggibile come operando.

**Il conto complessivo.** `DT` sul bus `A` vale lo 0,34% misurato più la densità: circa 8 byte su
`find_treasure` (§7.1 dei benchmark) e qualche byte nei contatori. Costa un registro, un driver di bus,
e da dodici a quindici encoding — `LDD`, `STD`, `ADDD`, `SUBD`, `CMPD`, `INCD`, `DECD`, `TAD`, `TDA`,
`DJNZD`, `BDZ`, `BDNZ` — più l'estensione delle regole di §5. `DT` sul bus `B` vale l'1,9% e apre i
confronti fra registri, ma rompe la simmetria.

Nessuna delle due è la voce con la resa migliore fra quelle aperte in §10: il post-incremento vale il
4,8% e non aggiunge registri.

## 14. Sketch del microcode

Non è un microcodice completo: è la lista dei segnali di controllo che il datapath di §8 richiede, e
la sequenza per le istruzioni rappresentative di ogni classe. Serve a verificare che il modello di
temporizzazione di §8.1 sia realizzabile e che non manchino percorsi.

### 14.1 Segnali di controllo

| Gruppo | Segnali | Larghezza |
|---|---|---|
| Sorgente bus `A` | `ACL`, `ACH`, `BPL`, `BPH`, `PCL`, `PCH`, `CH`, `F`, costante `00/FF` | 9 vie, 4 bit codificati |
| Valore della costante `A` | `0x00` oppure `0xFF` | 1 bit |
| Sorgente bus `B` | scratchpad, `DI`, costante zero | 3 vie, 2 bit |
| Funzione ALU | somma, sottrai, passa `B`, AND, OR, XOR, shift dx, shift sx | 3 bit |
| Carry in ingresso | zero, uno, `F.C`, carry interno | 2 bit |
| Bit entrante nello shift | `0`, `F.C`, bit di segno | 2 bit |
| Destinazione `R` | `ACL`, `ACH`, `BPL`, `BPH`, `PCL`, `PCH`, `CH`, `F`, `T`, `DO`, scratchpad | 11 abilitazioni, non esclusive |
| Sorgente bus indirizzi | metà dei registri, generatore di stack, campo `D`, `{R,T}` | 3 bit |
| Carico `MAR` | intero, oppure incremento | 2 bit |
| Ciclo esterno | nessuno, lettura, scrittura | 2 bit |
| `SPA` | carica da `D`, incrementa | 2 bit |
| Commit flag | `C V`, `N Z`, tutte, nessuna | 2 bit |
| Sequenziamento | prossimo, dirama su condizione, fine istruzione | 2 bit |

Sono circa 30 bit di parola di controllo, e la parte più larga è il gruppo delle abilitazioni di
destinazione, che non sono esclusive: il write-through della scratchpad accende insieme la scrittura
in scratchpad e il carico di `DO`, ed è il motivo per cui costa un ciclo invece di due.

### 14.2 Prelievo, comune a tutte

| Ciclo | Bus indirizzi | Esterno | Altro |
|---|---|---|---|
| F0 | `{PCH, PCL}` → `MAR` | lettura | `IR ← DI`; `PC` incrementa |

Il `PC` si incrementa da sé, essendo due contatori concatenati (§8), quindi il prelievo non consuma
l'ALU. Le istruzioni da due o tre byte ripetono F0 con `SPA ← DI[5:0]` sul secondo byte quando è un
byte flex.

### 14.3 `ADD d`, modo diretto — 4 cicli

| Ciclo | `A` | `B` | ALU | `R` verso | Note |
|---|---|---|---|---|---|
| F0 | | | | `IR` | prelievo opcode |
| F1 | | | | `SPA` | prelievo byte flex |
| E0 | `ACL` | `SP[SPA]` | somma, `Cin`=0 | `ACL` | `SPA` incrementa; carry interno ← `Cout` |
| E1 | `ACH` | `SP[SPA]` | somma, `Cin`=interno | `ACH` | commit `C V N Z` |

### 14.4 `STZC (BP)` — 4 cicli, la più corta delle indicizzate

| Ciclo | Bus indirizzi | `A` | ALU | `R` verso | Esterno |
|---|---|---|---|---|---|
| F0 | `{PCH,PCL}` → `MAR` | | | `IR` | lettura |
| E0 | `{BPH,BPL}` → `MAR` | | | | |
| E1 | | cost. `00` | passa `A` | `DO` | |
| E2 | | | | | scrittura |

Nessuna passata di indirizzo: è tutto il vantaggio dell'operando implicito. Confrontare con
`STZC (d),BP`, che fra F1 e E2 inserisce due cicli per sommare `BP` a `M16[SPA]` e caricare `MAR`
dalla coppia `{R, T}`.

### 14.5 `DNZC d` — 5 cicli, e perché è atomica

| Ciclo | `A` | `B` | ALU | `R` verso | Esterno |
|---|---|---|---|---|---|
| F0, F1 | | | | `IR`, `SPA` | lettura ×2 |
| E0 | | `SP[SPA]` | passa `B` | `CH` | commit `N Z` |
| E1 | cost. `FF` | `SP[SPA]` | somma | scratchpad, `DO` | salta se `Z` |
| E2 | | | | | scrittura, salta se `Z` |

L'atomicità non è una proprietà aggiunta: è che E0, E1 ed E2 sono cicli della stessa istruzione, e il
sequencer accetta interrupt solo dopo l'ultimo. I due cicli finali sono condizionati dallo `Z` di E0,
quindi con operando già nullo l'istruzione dura 3 cicli.

### 14.6 `BCC etichetta`, salto preso — 4 cicli

| Ciclo | `A` | `B` | ALU | `R` verso | Note |
|---|---|---|---|---|---|
| F0, F1 | | | | `IR`, spiazzamento in `DI` | |
| E0 | `PCL` | `DI` | somma | `PCL` | carry interno ← `Cout` |
| E1 | `PCH` | cost. `00`/`FF` | somma, `Cin`=interno | `PCH` | costante scelta dal bit 7 dello spiazzamento |

È l'unico punto in cui la costante `00`/`FF` viene selezionata da un bit del dato e non dalla
decodifica: il bit 7 dello spiazzamento latchato in `DI` pilota direttamente il valore della
costante, ed è così che si ottiene l'estensione di segno senza un percorso dedicato.

### 14.7 `ASR` — 3 cicli, e l'ordine invertito

| Ciclo | `A` | ALU | bit entrante | `R` verso | Note |
|---|---|---|---|---|---|
| F0 | | | | `IR` | prelievo |
| E0 | `ACH` | shift dx | bit 15 di `ACH` | `ACH` | **passata alta per prima**; carry interno ← bit 0 |
| E1 | `ACL` | shift dx | carry interno | `ACL` | commit `C N Z`; `C` ← bit 0 di `ACL` |

L'ordine è l'opposto di `ASL`, che fa `ACL` e poi `ACH`. Per il sequencer è un bit di
decodifica in più, per il datapath niente: il carry interno serve nelle due direzioni comunque.
`LSR` differisce solo per il bit entrante in E0, che è zero invece del segno, e `ROR` per il fatto
che viene da `F.C`.

### 14.8 Accettazione di interrupt — 14 cicli

| Ciclo | Bus indirizzi | Esterno | Note |
|---|---|---|---|
| I0 | gen. stack (`SP`) → `MAR` | | |
| I1–I2 | | scrittura ×2 | `F` e `0x00` verso `DO`, `MAR` incrementa |
| I3–I4 | | scrittura ×2 | `PCL` e `PCH`; `SP` avanza di due slot |
| I5 | vettore → `MAR` | | `I ← 0` |
| I6–I9 | | lettura ×2 | `PCL` e `PCH` dal vettore, via `R` |

Il vettore arriva sul bus indirizzi come costante di decodifica, non dalla ROM di microcodice: sono
due bit che selezionano fra `FFF8`, `FFFA`, `FFFC` e `FFFE`, con i dodici bit alti fissi.

### 14.9 Cosa lo sketch ha confermato e cosa no

Confermato: nessuna istruzione richiede due sorgenti sullo stesso bus nello stesso ciclo, nessuna
richiede due scritture in `MAR` in un ciclo, e il registro di carry interno basta a coprire sia le
catene aritmetiche sia il bit di transito degli scorrimenti a 16 bit — purché gli scorrimenti a destra
eseguano la passata alta per prima (§4.2).

Non verificato: la temporizzazione dentro il ciclo, cioè quanto dura una passata di ALU rispetto a un
accesso esterno. Se la memoria è più lenta dell'ALU il modello a un ciclo per accesso di §8.1 va
rivisto con stati di attesa, e i conteggi di §8.1 diventano un limite inferiore anche in quel senso.
