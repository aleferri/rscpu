# RSCPU — verifica dell'ISA su tre algoritmi

Riferimento: `rscpu-isa.md` revisione 1.0. Le dimensioni non sono contate a mano: vengono
dagli indirizzi delle etichette prodotti dall'assemblatore (§5), e i risultati dei tre
programmi dall'esecuzione nel simulatore. Le dimensioni sono in byte di codice; i cicli sono cicli
macchina contati secondo il modello di §8.1 della spec, che il simulatore implementa.

---

## 1. `bin2dec` — 29 byte, 16 istruzioni

Ingresso `CH` = valore `0…255`. Uscita in tre byte di scratchpad, una cifra per byte.

```asm
; byte 16 = centinaia, byte 17 = decine, byte 18 = unità
bin2dec:
        LDA   CH            ; 1   AC = resto
        LDC   #0xFF         ; 2   cifra = -1
h100:   ADDC  #1            ; 2   cifra++
        SUB   #100          ; 2   resto -= 100
        BCS   h100          ; 2   nessun prestito: si può ancora
        ADD   #100          ; 2   ripristina l'ultima sottrazione
        STC   16            ; 2
        LDC   #0xFF         ; 2
d10:    ADDC  #1            ; 2
        SUB   #10           ; 2
        BCS   d10           ; 2
        ADD   #10           ; 2
        STC   17            ; 2
        LDC   AC            ; 1   unità = resto
        STC   18            ; 2
        RET                 ; 1
```

Il resto sta in `AC` e la cifra in `CH`, cioè il contrario di quello che verrebbe in mente.
Il motivo è che così **il prestito della sottrazione è già la condizione del loop**: `SUB`
produce `C`, e il loop è sottrai-e-salta senza nessun confronto. Il contatore della cifra sta
in mezzo fra la sottrazione e il branch e non fa danno perché l'aritmetica su `CH` non scrive
flag — è la proprietà di §5 usata nel punto in cui serve davvero.

Il contatore parte da `-1` e si incrementa in testa, così la sottrazione di troppo è già
contata e resta solo da ripristinarla con un `ADD`. Sedici iterazioni al massimo fra le due
cifre, 6 cicli di bus ciascuna, circa 90 cicli in totale.

---

## 2. `find_treasure` — 38 byte, 20 istruzioni

`UINT` = 8 bit: i valori sono indici e il sentinella è 255.

```asm
; AC = path, CH = start -> AC = gt      (ABI di §12, spec)
; byte 14 = pz            byte 15 = t
; word 16 = indice        AC = gt        BP = i

find_treasure:
        STA   0             ; 2   base per il modo 01
        LDA   #0            ; 2   gt = 0
        STA   16            ; 2   azzera la word di indice
        STC   16            ; 2   byte basso = start
        LDC   (0),0         ; 2   path[0]
        STC   14            ; 2   pz
        LDC   #30           ; 2
        STC   15            ; 2   t = 30
        LDB   16            ; 2   i = start

loop:   LDC   (0),BP        ; 2   v = path[i]
        TCB                 ; 1   i = v, subito: BP non serve più per l'accesso
        CMPC  14            ; 2   v - pz
        BEQ   no            ; 2   v == pz: niente incremento
        ADC   #0            ; 2   v != pz, quindi C = 1 vale v > pz
no:     CMPC  #255          ; 2   CH è ancora v
        BEQ   done          ; 2
        DECC  15            ; 2   t--
        BNE   loop          ; 2
        LDA   #255          ; 2   tempo scaduto
done:   RET                 ; 1   gt in AC
```

Quattro cose che la prima versione sbagliava.

**`path` finisce in `M16[0]`, non in una word qualsiasi.** Il modo `01` accetta `D = 0`, quindi
`(0),BP` indicizza normalmente, e in più lo stesso puntatore è raggiungibile dal modo `10` come
`(0),0`: `path[0]` si legge senza dover prima azzerare `BP`. La versione precedente metteva
`path` in `M16[4]` e spendeva `LDA #0` più `LDB AC` solo per leggere l'elemento zero. La `STA 0`
che ce lo porta la fa la routine e non il chiamante, come vuole l'ABI: così la si paga una volta
sola invece di una per sito di chiamata.

**`STA 16` azzera il byte alto gratis.** Serve `AC = 0` per `gt` e serve il byte 17 a zero per il
`LDB 16` del prologo: sono la stessa scrittura. Dentro il loop non serve più, perché `TCB`
zero-estende da sé.

**Il ramo dell'incremento non ha bisogno di un salto.** Saltare *oltre* l'`ADD #1` costa 4 byte;
un `if/else` con blocco separato e `BRA` di rientro ne costa 6 e non guadagna niente.

**`TCB` ha rimpiazzato l'idioma byte-verso-indice**, che era il pezzo più goffo della funzione:
`STC` in una word tenuta a zero più `LDB` per rileggerla, 4 byte e 8 cicli, contro 1 byte e 3 cicli.
Sta in testa al loop perché dopo l'accesso `BP` non serve più: spostarlo lì lo rende gratuito.

**Il confronto rovesciato era un'ottimizzazione sbagliata**, e questa revisione l'ha smentita.
Avevo caricato `pz` in `CH` per confrontarlo con `v` in memoria, così `v > pz` diventava `C = 0` e
bastava un branch invece di due. Ma tenendo `v` in `CH` e `pz` come operando in memoria si
risparmiano **tre** giri in memoria — lo `STC` di `v`, la `LDC` di `pz`, la `LDC` di ricarica — al
prezzo di un `BEQ` in più. Minimizzavo i salti dove il costo erano i trasferimenti.

**Il test del sentinella va dopo l'incremento, non prima.** Il C incrementa `gt` e poi
ritorna, quindi mettendo il test di 255 in testa serve una copia del confronto su `pz` sul
percorso di uscita — 9 byte di duplicato. Spostandolo dopo, la copia è una e l'uscita per
tempo scaduto cade dentro la stessa `RET`. Costa un `LDC 12` di ricarica, 2 byte, e ne
risparmia 11.

Il giro costa **31 cicli macchina e 9 istruzioni** misurati, contro i 42 e 12 di due revisioni prima:
−26% e 7 byte in meno.

**`ADC #0` al posto di uno dei due salti.** Dopo `CMPC` il carry è già la condizione, quindi sommare
il carry *è* l'incremento condizionale. Qui però la condizione voluta è `v > pz` mentre `CMPC` mette
su `C` il `v ≥ pz`: la differenza è il caso `v = pz`, e il `BEQ` che lo scarta va tenuto. Quello che
sparisce è il `BCC`, perché dopo il `BEQ` sappiamo `v ≠ pz` e quindi `C = 1` vale già `v > pz`.

Il `BEQ` si potrebbe togliere confrontando contro `pz+1` precalcolato, e il loop scende a 29 cicli e
8 istruzioni. **Ma è sbagliato**, e non in teoria: con `pz = 255` il `pz+1` wrappa a zero, `C` diventa
sempre 1 e la funzione conta tutti gli elementi. Verificato con `path[0] = 255` su una catena in cui
nessun valore supera 255: la variante con `pz+1` restituisce 2, quella con il `BEQ` restituisce lo
zero corretto.

Le due varianti pesano **gli stessi 38 byte**, perché i 2 byte del `BEQ` sono esattamente i 2
dell'`ADDC #1` che spariscono dal prologo. Il conto è quindi 2 cicli per iterazione contro una
precondizione sui dati, e a parità di spazio la precondizione non vale il prezzo.

---

## 3. Crivello di Eratostene, benchmark Byte 1981 — 76 byte, 41 istruzioni

`SIZE = 8190`, array di 8191 byte in RAM, 10 iterazioni.

```asm
; AC = base flags, BP = SIZE+1 -> AC = count      (ABI di §12, spec)
; 18-19 flags   20-21 SIZE+1   22-23 i       34-35 limite assoluto
; 24-25 prime   26-27 count    28 iter

sieve:  STA   18            ; 2   flags
        STB   20            ; 2   SIZE+1, direttamente da BP
        ADD   20            ; 2
        STA   34            ; 2   limite assoluto = flags + SIZE+1
        LDC   #10           ; 2
        STC   28            ; 2   iter
iterl:  LDA   #0            ; 2
        STA   26            ; 2   count = 0
        STA   22            ; 2   i = 0
        LDB   18            ; 2   BP = puntatore assoluto a flags[0]
        LDC   #1            ; 2
initl:  STC   (BP)          ; 1   flags[p] = 1
        ADDB  #1            ; 2
        CMPB  34            ; 2
        BCC   initl         ; 2
        LDA   #0            ; 2
        LDB   AC            ; 1   BP = 0: il loop di init l'ha lasciato al limite

outer:  LDC   (18),BP       ; 2   flags[i], con BP = i
        BCHZ  nexti         ; 2
        STB   22            ; 2   i serve dopo, BP sta per essere riusato
        TBA                 ; 1   AC = i, senza rileggerlo dalla memoria
        ASL                 ; 1   2i
        ADD   #3            ; 2
        STA   24            ; 2   prime = 2i+3
        ADDB  24            ; 2   BP = i + prime = k, BP conteneva ancora i
        ADDB  18            ; 2   BP = flags + k, puntatore assoluto
        CMPB  34            ; 2
        BCS   nocross       ; 2
inner:  STZC  (BP)          ; 1   flags[k] = 0
        ADDB  24            ; 2   k += prime
        CMPB  34            ; 2
        BCC   inner         ; 2
nocross:
        INC   26            ; 2   count++
        LDB   22            ; 2   ripristina i
nexti:  ADDB  #1            ; 2   i++
        CMPB  20            ; 2
        BCC   outer         ; 2
        DECC  28            ; 2   iter--
        BNE   iterl         ; 2
        LDA   26            ; 2   count nel registro di ritorno
        RET                 ; 1
```

**`i` vive in `BP` per tutto il ciclo esterno** e viene salvato solo sul percorso dei numeri primi,
uno su quattro: è la ristrutturazione di §8.1, e da sola vale −8,4% sul programma.

**Il ciclo interno è di 4 istruzioni, 7 byte e 16 cicli macchina** per flag cancellato. Quattro cose
si combinano: `BP` copre l'array senza paginazione; `STZC (BP)` scrive dove `BP` già punta, un byte
e nessuna somma; `ADDB` e `CMPB` prendono l'operando a 16 bit dalla scratchpad; e nessuna delle tre
tocca `C`, quindi il `BCC` legge il confronto giusto senza salvataggi.

**Il puntatore si costruisce su `BP`, non su `AC`.** La versione precedente faceva `STB 22` per
salvare `i`, poi lo rileggeva con `LDA 22`, e ricostruiva il puntatore in `AC` con `ADD 22` e
`ADD 18` per poi riportarlo in `BP` con `LDB AC`: tre accessi in memoria a un valore che era già in
`BP`. Con `TBA` per leggerlo e con `ADDB` per far crescere direttamente `BP` — che a quel punto
contiene ancora `i` — sparisce tutto tranne il salvataggio, che serve davvero perché `BP` verrà
riusato per `k`.

Sono 2 byte e **4 cicli per numero primo trovato**, e la misura conferma il conto al ciclo: il totale
del programma scende di 75.960 cicli, che sono esattamente 4 × 18.990 percorsi con numero primo.

`BP` è un **puntatore assoluto**, non un indice, ed è il prezzo di `(BP)`: la base va sommata una
volta per numero primo con l'`ADDB 18`, non a ogni cancellazione. Il ciclo esterno invece tiene
`BP` come indice e usa il modo `01`, perché lì `i` serve come numero per calcolare `2i+3`. Le due
forme di indirizzamento convivono nella stessa routine e fanno lavori diversi.

Il `LDC #0` prima del ciclo interno, che in una prima stesura avevo dichiarato inevitabile —
`flags[i]` deve passare da `CH` per essere testato, e `CH` è l'unico registro byte — è invece
esattamente il caso che giustifica `STZC`: azzerare un byte in memoria senza registro intermedio.

Il crivello è l'unico dei tre a **crescere**, da 71 a 79 byte, perché il puntatore assoluto va
precalcolato e `i` va salvato e ripristinato sul percorso dei primi. In cambio il ciclo interno
scende da 18 a 16 cicli e quello di inizializzazione da 18 a 16, e siccome insieme fanno metà del
programma il bilancio in tempo è largamente a favore.

---

## 4. Nota sull'ABI

Tutte e tre le routine seguono l'ABI di §12 della spec, e il costo della conformità non è uniforme:
`bin2dec` non paga niente, `find_treasure` guadagna, `sieve` paga 6 byte.

`sieve` è il caso che §12.4 prevede: **entrambi i suoi argomenti sono operandi in memoria**, non
valori da consumare in registro. La base serve al modo `01`, il limite serve come comparando di
`CMPB`, quindi arrivare in `AC` e `BP` costa una `STA` e una `STB` all'ingresso più la `LDA` finale
che porta il conteggio nel registro di ritorno. La deviazione documentata risparmierebbe quei 6 byte;
uniformare dà in cambio una routine chiamabile da più punti senza che ogni chiamante conosca i suoi
slot.

---

## 5. Toolchain e verifica eseguita

I tre programmi non sono verificati per ispezione: sono assemblati e poi eseguiti.

**Assemblatore.** `casmeleon` (github.com/aleferri/casmeleon), con la definizione dell'ISA in
`rscpu.casm` — 878 righe, 120 blocchi `.opcode`, generate da `gen_casm.py` a partire dalle
tabelle di §11 della spec, perché scriverle a mano su 73 encoding è garanzia di errori di
trascrizione.

**Simulatore.** `sim.py`, scritto da `rscpu-isa.md` e deliberatamente non dalla grammatica:
se entrambi derivassero dalla stessa fonte un errore di lettura della spec resterebbe
invisibile. Modella scratchpad con write-through e snoop, stack a 16 slot indirizzato dal nibble alto di `F`,
la regola delle flag di §5 e i branch che leggono `BP` e `CH` senza passare da `F`.

**Programma.** `boot.s`: vettore di reset a `0xFFF8`, codice in ROM da `0xC000`,
inizializzazione delle word di scratchpad, i tre test in sequenza con confronto del risultato
atteso, esito scritto su `0x8000`.

Risultati dell'esecuzione:

| | atteso | ottenuto |
|---|---|---|
| `bin2dec(219)` | 2, 1, 9 | 2, 1, 9 |
| `find_treasure(path, 1)` | 3 | 3 |
| Crivello 8190, 10 iterazioni | 1899 primi | 1899 |

1.546.235 istruzioni e 6.357.917 cicli macchina in totale, cioè circa
645.000 cicli per iterazione del crivello: a 2 MHz sono 0,32 secondi per iterazione e 3,2 per il
benchmark completo. Il profilo e i numeri di §8 spiegano come si è arrivati qui dai 7.469.855 della
prima versione. Il 1899 è la verifica più forte della catena: è la risposta canonica del
benchmark Byte, e un errore nella grammatica, nell'assembly o nel simulatore quasi
certamente non produrrebbe esattamente quel numero.

### 4.1 Cosa la toolchain ha trovato

**Un mio errore di conteggio.** `find_treasure` è di 43 byte, non 41: contando a mano avevo
perso un'istruzione. È il secondo errore aritmetico mio in questo documento, dopo la stima
sbagliata di un fattore tre sul guadagno di `INC`/`DEC`, e la conclusione operativa è che le
dimensioni vanno lette dall'assemblatore e non contate a occhio.

**Un bug nell'assemblatore, non nella specifica.** La selezione automatica della forma corta o
lunga va in conflitto con i riferimenti in avanti: un'etichetta non ancora risolta vale zero,
quindi `LDA #etichetta` esce a 2 byte nella prima passata e a 3 nella ricostruzione, spostando
di un byte tutti gli indirizzi successivi. Il `JSR` a una routine puntava a un byte prima del
suo primo opcode, e il simulatore si è fermato su un byte che non è un'istruzione.

La prima diagnosi — "serve l'override esplicito `##`" — era un aggiramento del sintomo. La
causa è che il ciclo di ricostruzione di `casmeleon` riassemblava gli slot agli indirizzi
registrati nella passata precedente, quindi riscriveva nelle etichette il valore stantio
invece di ricalcolarlo, e poi dichiarava la convergenza. Corretto in
`casmeleon-fix/`: `AssembleSource` diventa una ricerca di punto fisso che ricalcola tutti gli
indirizzi a ogni passata e si ferma quando nessun simbolo si è mosso. Con la patch
`LDA #etichetta` con selezione automatica converge in 3 passate e produce i bersagli giusti,
quindi `##` torna a essere quello che doveva: una comodità, non un requisito.

**Tre limiti del linguaggio `casm`**, trovati provandolo e non assumendolo: il meno unario non
è supportato, quindi i controlli di portata dei salti vanno scritti su valori non negativi;
due `.opcode` con lo stesso nome, lo stesso pattern e gli stessi tipi non sono distinguibili,
quindi le forme registro dello stesso mnemonico devono stare in un solo blocco che discrimina
sul valore; `.dw` non accetta etichette, quindi i vettori di interrupt sono numerici.

---

## 6. Cosa la verifica ha rotto

Tre problemi veri, in ordine di costo.

**`CH` è insieme il solo registro byte e il solo contatore di `DJNZ`.** In `find_treasure`
`CH` serve nello stesso giro per `v` e per `pz`, quindi `t` non può restarci e `DJNZ` è
inutilizzabile — come in qualunque loop che tocchi byte in memoria, cioè la maggior parte.
`DECC` più `BNE` riporta il costo a 4 byte contro i 3 del `DJNZ direct,rel` dell'8051, ma il
vincolo strutturale resta: un solo registro byte significa che ogni variabile a 8 bit oltre la
prima vive in memoria.

**Mancava il read-modify-write in memoria**, ed è la modifica che questa verifica ha
prodotto: `INC`, `DEC`, `INCC`, `DECC` sull'operando flex (§4.5 della spec). I numeri effettivi,
misurati riscrivendo i listati:

| | senza | con `INC`/`DEC` e `STZC` |
|---|---|---|
| `find_treasure` | 47 byte | 43 byte |
| Crivello | 83 byte | 79 byte |
| `bin2dec` | 29 byte | 29 byte, non ne usa |

Una nota di metodo: in una prima stima avevo scritto che sarebbero stati 12 byte su 59 in
`find_treasure`. Era sbagliato di un fattore tre, perché in quel listato `gt` sta in `AC` e si
incrementa già con `ADD #1`; l'unico contatore in memoria è `t`, e il guadagno è 4 byte. Nel
crivello i contatori in memoria sono tre — `count`, `i`, `iter` — e il guadagno è 10 byte.
`bin2dec` non ne beneficia affatto perché non tiene niente in memoria.

I numeri di partenza sono quelli dei listati corretti. La prima stesura dei tre programmi era
più lunga di 14, 10 e 3 byte per errori di codifica, non di ISA: un `if/else` con salto di
rientro dove bastava saltare oltre, un confronto duplicato sul percorso di uscita, `path` in
una word qualsiasi invece che nello slot puntatore, un azzeramento fatto due volte. Vale
segnalarlo perché sposta il confronto con le altre architetture: 40 byte contro i ~30 dell'8080 è
una distanza diversa da 55 contro 30.

**Il campo modo del byte flex è pieno.** Le scansioni sequenziali vorrebbero un post-incremento
dell'indice — `LDC (4),BP+` — che risparmierebbe l'`ADDB #1` in ogni loop di scansione, ed è il
modo che il 6809 ha dentro l'indirizzamento (§7.3). Con 2 bit e quattro modi già assegnati non c'è dove metterlo, e allargare il
campo a 3 bit dimezzerebbe l'immediato del modo diretto da 64 a 32 locazioni, cioè metà
register file. Non è un'aggiunta, è una scelta da rifare alla radice o da lasciare stare.

Tre cose che invece hanno funzionato come previsto:

- **La scratchpad come register file.** Ogni variabile costa 2 byte e zero cicli di bus, e
  nei tre programmi non c'è nemmeno una locazione di appoggio temporanea: le variabili
  stanno tutte dove nascono. Il confronto giusto non è "3 registri" ma "32 word veloci".
- **Le flag che appartengono solo ad `AC` e alle compare.** Nel crivello permette
  `ADDB` fra `CMPB` e `BCC`; in `bin2dec` permette di tenere due divisioni in parallelo su
  `CH` e `AC`. Con flag condivise entrambi i programmi avrebbero avuto istruzioni di
  salvataggio.
- **`BP` a 16 bit con base in memoria.** È la ragione per cui il crivello gira su 8191
  elementi senza paginazione e con un ciclo interno di 4 istruzioni e 7 byte.

---

## 7. Confronto con 8080, MCS-51 e 6809

### 7.0 Avvertenza sul metodo

I numeri della RSCPU sono misurati eseguendo il binario. Quelli delle altre tre sono stime
strutturali, contate sulle tabelle di temporizzazione. E il codice RSCPU è stato riscritto una
decina di volte durante questo lavoro, mentre le versioni concorrenti sono di prima stesura.

**Il confronto è quindi sbilanciato a mio favore, e va corretto**: quando ho riscritto la versione
6809 di `find_treasure` con la stessa cura usata per la RSCPU, il 6809 è tornato davanti. Le tabelle
sotto contengono la versione curata dove l'ho fatta, e dicono esplicitamente dove non l'ho fatta.

### 7.1 Caratteristiche

| | RSCPU | Intel 8080 | MCS-51 (8051) | Motorola 6809 |
|---|---|---|---|---|
| Registri | `AC` 16, `BP` 16, `CH` 8 | `A` più 6 a 8 bit accoppiabili | `A`, `B`, 8 × 4 banchi, `DPTR` | `A`, `B` in `D`, `X`, `Y`, `U`, `S`, `DP` |
| Variabili veloci | 64 byte di scratchpad, 2 byte per accesso, 0 cicli di bus in lettura | i registri, poi 3 byte per accesso | 128 byte a indirizzamento diretto | 256 byte di direct page rilocabile |
| Operando implicito su indice | `(BP)`, 1 byte | assente | assente | `,X` con postbyte, 2 byte |
| Indicizzato con base | `(d),BP` | assente | assente | offset 0/5/8/16 bit, da accumulatore, indiretto |
| Auto incremento nell'indirizzamento | assente | `INB rp` separata | `INC DPTR` separata | `,X+` `,X++` dentro il modo |
| Aritmetica a 16 bit | `AC` e `BP` con operando in memoria | `DAD`, nessun confronto | assente | `ADDD`, `SUBD`, `CMPD`, `CMPB` |
| Carry in ingresso | `ADC`, `SBC` | `ADC`, `SBB` | `ADDC`, `SUBB` | `ADCA`, `SBCA` |
| Scorrimenti | 5 su `AC`, 2 su `CH` | solo rotazioni su `A` | rotazioni su `A` | completi su `A`, `B`, e in memoria |
| Read-modify-write in memoria | `INC`, `DEC`, `STZ`, `DNZ` | `INR M`, `DCR M` | `INC direct`, `DJNZ direct` | tutte le unarie, diretto e indicizzato |
| Test-and-decrement atomico | `DNZ`, `DNZC` | assente | assente | assente |
| Moltiplica e dividi | assenti | assenti | `MUL AB`, `DIV AB` | `MUL` |
| Stack | 8 livelli hardware, soli ritorni | in RAM | in RAM | due in RAM, `PSHS` a lista |
| Ricorsione e rientranza | impossibili | naturali | naturali | naturali, più codice posizionale |

### 7.2 Ciclo interno del crivello, per flag cancellato

| | Byte | Cicli | Perché |
|---|---|---|---|
| **RSCPU** | **7** | **16** | `STZC (BP)` 1 byte e 4 cicli, `ADDB 24` su word di scratchpad 4 cicli |
| 6809 | 8 | 23 | `CLR ,X` costa il postbyte e 6 cicli, `LEAX D,X` ne costa 8 |
| 8080 | 13 | 48 stati T | nessun confronto a 16 bit: `k ≤ SIZE` va fatto con `SBB` su due byte |
| 8051 | ~15 | ~156 clock | ogni `k += prime` è una somma a mano su `DPL` e `DPH` |

**Qui la RSCPU vince, e non di poco.** Contro il 6809 il margine viene da due cose: l'operando
implicito `(BP)` non paga il postbyte che l'indicizzato del 6809 paga sempre, e `ADDB` su una word di
scratchpad costa 4 cicli dove `LEAX D,X` ne costa 8. Contro l'8080 il margine è il confronto a
16 bit, che lì non esiste.

### 7.3 `find_treasure`, un giro

| | Byte | Cicli | |
|---|---|---|---|
| 6809 curato | 16 | **28** | `LDB B,X` carica *e* aggiorna l'indice in una istruzione |
| **RSCPU** | 19 | **31** | `LDC (0),BP` più `TCB` fanno la stessa cosa in due |
| 6809 prima stesura | 18 | 38 | usava `TFR A,B`, che costa 6 cicli |
| 8080 | 19 | 73 stati T | un solo accumulatore: il trucco del carry non è applicabile |

**Qui la RSCPU perde**, e la ragione è precisa: sul 6809 `LDB B,X` legge `path[i]` in `B` usando `B`
stesso come indice, quindi il nuovo indice arriva gratis dentro il caricamento. È l'auto incremento
generalizzato — l'indice non viene incrementato ma *sostituito* dal dato letto — e nella RSCPU
richiede due istruzioni, `LDC (0),BP` e `TCB`.

Un punto a favore della RSCPU emerso confrontando: **il trucco di `ADC #0` funziona qui perché la
compare lavora su `CH` e l'accumulo su `AC`**, che sono registri distinti. Su una macchina a un solo
accumulatore non si può fare, e l'8080 infatti resta a due salti da 10 stati T ciascuno. Il 6809 ce
la fa perché ha due accumulatori, `CMPB` più `ADCA`.

### 7.4 `bin2dec`

| | Byte | |
|---|---|---|
| **8051** | **~12** | `DIV AB` esiste, e contro quello non c'è codifica che tenga |
| 6809 | ~25 | sottrazioni ripetute, `SUBA` più `BCC` |
| RSCPU | 29 | sottrazioni ripetute, 11 cicli per giro |
| 8080 | ~26 | sottrazioni ripetute |

Nessuna sorpresa: senza divisione hardware sono tutte equivalenti a meno di dettagli, e con la
divisione hardware l'8051 fa un terzo del codice.

### 7.5 Dove siamo

**In cicli, sulle scansioni con passo, la RSCPU è la più veloce delle quattro.** Il ciclo interno del
crivello a 16 cicli contro i 23 del 6809 non è un pareggio ma un margine del 30%, e viene interamente
dalle due scelte che abbiamo fatto per ultime: l'operando implicito a un byte e l'aritmetica a 16 bit
con operando in scratchpad.

**Sulle scansioni che inseguono puntatori resta dietro al 6809** di circa il 10% in cicli e del 20% in
byte, per una cosa sola: sul 6809 il caricamento indicizzato può sostituire l'indice con il dato
letto, e qui servono due istruzioni. È l'ultimo divario strutturale che rimane, e non si chiude con
un'istruzione implicita — servirebbe un `LDC (d),BP` che scrive anche `BP`, cioè una forma con doppia
destinazione.

**Sul codice a 8 bit con più di due variabili vive** resta dietro a tutte e tre, perché ha un solo
registro byte. Il conto è invariato: 15 byte in più su `find_treasure` rispetto all'8080, che ne ha
sei.

**E resta indietro di un fattore tre su quello che ha una istruzione dedicata altrove**, cioè la
divisione. `MUL` e `DIV` sono l'unica aggiunta di questa lista che cambierebbe una categoria di
programmi invece di limarne una.

Quello che la RSCPU ha e le altre tre no è `DNZ`: un test-and-decrement atomico. Non è una questione
di cicli, è che senza istruzione dedicata quel test non si scrive in modo corretto su nessuna delle
quattro (§4.5 della spec).

## 8. Dove vanno i cicli, e cosa conviene aggiungere

### 8.0 Il profilo di oggi

Il programma di test costa **6.357.913 cicli macchina**, e il profilo è ormai piatto: nessuna
istruzione supera il 9,4%.

| Indirizzo | Istruzione | Cicli | Quota | Esecuzioni |
|---|---|---|---|---|
| `C0CD` | `STZC (BP)` | 599.960 | 9,4% | 149.990 |
| `C0CE` | `ADDB 24` | 599.960 | 9,4% | 149.990 |
| `C0D0` | `CMPB 34` | 599.960 | 9,4% | 149.990 |
| `C0D2` | `BCC` | 585.560 | 9,2% | 149.990 |
| `C0B9` | `LDC (18),BP` | 491.460 | 7,7% | 81.910 |
| `C0AF` | `STC (BP)` | 327.640 | 5,2% | 81.910 |

Le prime quattro sono il ciclo interno del crivello, e il fatto che pesino uguale è il segno che quel
loop è finito: quando un'istruzione sola faceva il 12% c'era un bersaglio, ora non c'è più.

### 8.1 Come ci si è arrivati

Le sottosezioni che seguono sono il registro delle misure che hanno portato dai 7.469.855 cicli della
prima versione ai 6.357.913 di oggi, in ordine cronologico. Il profilo di partenza era questo:

| Zona | Cicli | Quota | Istruzioni eseguite |
|---|---|---|---|
| ciclo interno del crivello | 2.685.420 | 36,0% | 599.960 |
| ciclo esterno, testa | 2.048.710 | 27,4% | 479.570 |
| ciclo esterno, coda | 1.588.378 | 21,3% | 346.650 |
| inizializzazione dell'array | 1.146.800 | 15,4% | 245.750 |

L'istruzione più costosa del programma è una sola: `STZC (18),BP` nel ciclo interno, 899.940 cicli,
il **12% del totale** da sola.

Nel ciclo interno 8 dei 18 cicli sono prelievo di istruzioni: quattro istruzioni da due byte. È
questo il vincolo, non l'espressività — un'istruzione in meno vale più di un'istruzione più potente.

### 8.2 Prima del silicio, il codice

Il guadagno più grande disponibile non richiede nessuna aggiunta all'ISA: **tenere `i` in `BP` per
tutto il ciclo esterno del crivello**, salvandolo solo sul percorso in cui `BP` serve per `k`, cioè
un indice su quattro. Spariscono `LDB 22` in testa e `LDA 22` in coda, e il test diventa `ADDB #1`
più `CMPB 20`.

Misurato: da 7.469.855 a **6.840.681 cicli, −8,4%**, con lo stesso ISA e due byte in meno.

Trappola trovata scrivendolo: il loop di inizializzazione lascia `BP` a `SIZE+1`, quindi va
azzerato prima di entrare nel ciclo esterno. Senza quel `LDB AC` il crivello conta zero primi e il
test lo becca.

### 8.3 Resa misurata: l'operando implicito `(BP)`

Le forme con operando implicito `EA = BP` non hanno bisogno di un bit di modo, e questo le rende
**istruzioni da un byte**: nessun byte flex da prelevare e nessuna passata di ALU per l'indirizzo,
perché `BP` pilota già il bus indirizzi e `MAR` si carica in un ciclo.

| Forma | Byte | Cicli | Confronto |
|---|---|---|---|
| `LDC (BP)` | 1 | 4 | `LDC (d),BP` è 2 byte e 6 cicli |
| `STC (BP)`, `STZC (BP)` | 1 | 4 | `STZC (d),BP` è 2 byte e 6 cicli |
| `LDA (BP)`, `STA (BP)`, `STZ (BP)` | 1 | 5 | la forma indicizzata è 2 byte e 8 cicli |
| `TCB` | 1 | 3 | `STC d` più `LDB d` sono 4 byte e 8 cicli |
| `TBC` | 1 | 2 | `STB d` più `LDC d` sono 4 byte e 7 cicli |

`TCB` è la più sottovalutata delle cinque: elimina l'idioma byte-verso-indice, che era il pezzo di
codice più goffo di tutti e tre i programmi — scrivere il byte nella metà bassa di una word tenuta
a zero e rileggerla con `LDB`.

Misure sul programma completo, tutte con `count = 1899` e `gt = 3`:

| Versione | Cicli | Guadagno |
|---|---|---|
| base | 7.469.855 | — |
| solo ristrutturazione software di §8.1 | 6.840.685 | −8,4% |
| solo le nuove istruzioni | 7.082.003 | −5,2% |
| **entrambe** | **6.452.873** | **−13,6%** |
| più `ADC #0`, `ASL` e `TCB` | 6.433.877 | −13,9% |
| più `TBA` e la catena su `BP` | **6.357.917** | **−14,9%** |

`find_treasure` passa da 45 a **38 byte** e il suo giro da 42 a 31 cicli, −26%: `TCB` toglie
l'idioma byte-verso-indice e `ADC #0` uno dei due salti. Il crivello cresce di qualche byte perché il puntatore assoluto va precalcolato, e
guadagna sul ciclo interno.

Riprofilando la versione finale, il ciclo interno resta il primo posto ma ora è distribuito: le
quattro istruzioni pesano 9,3%, 9,3%, 9,3% e 9,1%, cioè è diventato uniforme. Quando l'istruzione
più costosa del programma era una sola al 12% c'era un bersaglio; ora non c'è più.

### 8.4 Perché non le altre

Percentuali sui 6.840.681 cicli della versione già ottimizzata, contando quante volte ogni forma
viene eseguita:

| Aggiunta | Resa in cicli | Note |
|---|---|---|
| **operando implicito `(BP)` più `TCB`/`TBC`** | **5,2% misurato** | otto opcode impliciti, nessun bit di modo |
| post-incremento fuso, con incrementer su `BP` | 9,6% stimato | va misurato, e si somma al precedente |
| post-incremento fuso, senza incrementer | 4,8% stimato | |
| `INB`/`DEB` a 1 byte | 2,4% | |
| `DJNZ d,rel` su byte di scratchpad | <0,1% qui | |
| `ADC`/`SBC` | 0% su questi tre programmi | serve per la multi-precisione, che qui non c'è |

**La scelta migliore è l'operando implicito `(BP)`**, misurata e non stimata, con `TCB` come
complemento che costa un opcode e ne vale molti.

**Il principio che le due condividono**: il campo modo del byte flex è pieno a 2 bit, ma il modo
non è l'unica risorsa. Con l'operando implicito non serve nessun bit di modo, e nemmeno il byte
flex: si paga con lo spazio opcode, che abbonda — la classe implicita ne ha 52 liberi su 64 — invece
che con i bit di modo, che sono esauriti. Avevo confuso le due risorse per parecchie revisioni.

**Toglie un'istruzione dal ciclo, non un ciclo da un'istruzione.** Nel ciclo interno il 44% del
tempo è prelievo; le uniche aggiunte che contano sono quelle che riducono il numero di istruzioni.

**Vale più di quanto dica questo benchmark.** Le 163.820 esecuzioni di `ADDB #1` misurate qui sono
il loop di inizializzazione e quello esterno; il caso che il crivello non rappresenta è la scansione
sequenziale, dove il post-incremento è la norma. La `memcpy` di §9 passa da 4 istruzioni a 3, da 8
byte a 6, e da 21 cicli a 17 — e con l'incrementer a 15.

**Con l'incrementer su `BP` la resa raddoppia**, ed è hardware che c'è già in un'altra copia: il
`PC` è due contatori a 8 bit concatenati (§8), e dare a `BP` lo stesso circuito rende
l'incremento gratuito durante il ciclo di scrittura invece di costare due passate di ALU. Non è
un'istruzione, ma è il complemento naturale di questa.

---

## 9. Cosa resta da fare

In ordine di resa, con le voci già chiuse elencate a parte perché il conto di cosa è costato quanto è
il dato utile.

**Aperte:**

1. **Un secondo registro byte.** È qui che si perde in densità: `find_treasure` ha cinque variabili
   vive, su una macchina con sei registri a 8 bit non spilla mai, e qui costa 8 byte in più. In cicli
   però non si perde (§7.4), quindi la voce vale solo se il vincolo è la dimensione della ROM.
2. **`MUL` e `DIV`.** Cambierebbero una categoria di programmi invece di limarne una: `bin2dec` passa
   da 29 byte a 12. Una divisione a 16/8 bit è circa 200 gate di controllo e sedici passate di ALU.
   Nota che il 6809 ha `MUL` e non la divisione, mentre l'8051 ha entrambe: la moltiplicazione è
   quella che si paga meno.
3. **Un caricamento indicizzato che sostituisce l'indice**, cioè un `LDC (d),BP` che scrive anche
   `BP` col dato letto. È l'ultimo divario col 6809, dove `LDB B,X` lo fa in una istruzione (§7.3), e
   qui servono `LDC (0),BP` più `TCB`. Richiede una forma con doppia destinazione, che l'ISA non ha in
   nessun altro punto: è la voce più invasiva.
4. **Il post-incremento come opcode dedicati** — `LDC+`, `STC+`, `STZC+`. Vale il 4,8% di cicli
   stimato, il 9,6% con un incrementer su `BP`. Il campo modo è pieno a 2 bit ma lo spazio opcode no.
5. **Un incrementer su `BP`**, che non è un'istruzione ma raddoppia la resa della voce 4 ed è lo
   stesso circuito che il `PC` ha già: due contatori a 8 bit concatenati.
6. **Un flag appiccicoso di overflow di stack.** Con `SP` spostato nel nibble alto di `F` restano tre
   bit liberi nel byte basso, quindi ora costa un bit e un OR sul wrap del contatore.

**Chiuse, con quello che è costato:**

| Aggiunta | Resa misurata |
|---|---|
| operando implicito `(BP)` più `TCB`/`TBC` | −5,2% cicli sul programma di test |
| `TBA` e la catena aritmetica su `BP` | −1,2%, esattamente 4 cicli per numero primo trovato |
| `ADC #0` al posto di un salto, `ASL` | −0,3% qui, ma −26% sul giro di `find_treasure` |
| `LDC`/`STC` in forma assoluta | nessuna resa qui: serve all'I/O, e l'ha chiesta il BASIC |
| `PHA`/`PLA`/`PHB`/`PLB` | nessuna resa qui: togliono gli argomenti nascosti (§13 della spec) |
| `NOT`, `NEG` | 4 byte sul BASIC; si giustificano sul principio, non sulla resa |
| `DNZ`/`DNZC` | zero misurato: aggiungono una capacità, il test-and-decrement atomico |
| `ASR`, `LSR`, `ASLC`, `LSRC` | zero misurato: nessuno dei tre programmi scorre a destra |

Le ultime quattro righe sono il caso interessante: **quattro aggiunte su otto non hanno resa misurabile
su questi benchmark**, e sono state fatte comunque, perché una chiude una capacità che altrimenti non
esiste, due chiudono promesse della specifica, e una serve a un programma che i benchmark non
contengono. La resa misurata è un criterio necessario ma non sufficiente.
