# Toolchain RSCPU

Contenuto:

| File | Cosa è |
|---|---|
| `rscpu.casm` | definizione dell'ISA per casmeleon, 104 encoding più 14 alias |
| `gen_casm.py` | genera `rscpu.casm` dalle tabelle opcode di §11 della spec |
| `boot.s` | boot, inizializzazione dati, i tre test con verifica dell'esito |
| `sim.py` | simulatore scritto dalla spec, non dalla grammatica; conta i cicli col modello di §8.1 |
| `boot-rom.bin` | immagine ROM assemblata, 16 KB da `0xC000` |
| `basic-probe/basic.s` | `mul16` a 32 bit e `div16`, la catena di carry attraverso la memoria |
| `basic-probe/basic2.s` | dispatch a tabella e confronto con tabella di parole chiave |
| `basic-probe/basic3.s` | `mul16` troncato, `div16` in loco, `print_dec`, dispatch con `.dw` di etichette |
| `tinybasic/tb.s` | interprete Tiny BASIC, 2615 byte |
| `tinybasic/tb_test.py` | regressione: 41 prove, 13 relazioni, 25 programmi |
| `tinybasic/tb-rom.bin` | immagine ROM dell'interprete |
| `tinybasic/primi.bas` | programma BASIC: i primi fino a 40 |
| `tinybasic/somme.bas` | programma BASIC: `FOR` annidati e somme parziali |
| `optest/optest.s` | copertura delle istruzioni che i programmi di prova non esercitano |
| `brcheck.py` | trova i branch relativi fuori portata, dicendo quale e dove |
| `optest/optest.py` | verificatore: 19 istruzioni con i loro casi limite |

## Come rifare tutto

```sh
git clone --depth 1 https://github.com/aleferri/casmeleon.git
cd casmeleon && GOPROXY=direct GOSUMDB=off go build -o ../casm ./cmd/casmeleon && cd ..
python3 gen_casm.py
./casm -lang=rscpu.casm -endian=little boot.s
python3 sim.py boot.bin
```

`GOPROXY=direct` serve perché il proxy dei moduli Go non è raggiungibile da qui; le
dipendenze arrivano da GitHub.

## Esito atteso

```
reset vector -> C000
istruzioni eseguite: 1546235
cicli di bus:        3250426
cicli macchina:      6357917 (modello di §8.1)
terminato: sì (loop di halt)
porta 0x8000 = A5
bin2dec  -> centinaia=2 decine=1 unita=9
find_treasure -> gt=3
crivello -> count=1899
TUTTI I TEST PASSATI
```

## Note sulla grammatica

Tre limiti di `casm` che la definizione aggira, trovati provandoli:

- il meno unario non è supportato, quindi il controllo di portata dei salti relativi è
  scritto sulla differenza a 16 bit non segnata (`> 127` e `< 0xFF80`);
- due `.opcode` con lo stesso nome, pattern e tipi non sono distinguibili dal match, quindi
  `LDA BP` e `LDA CH` stanno in un solo blocco che discrimina sul valore del registro;
- **`.error` non stampa il suo messaggio**: abortisce la funzione e il chiamante si lamenta con
  `len of formal returns and effective returns diffs, expected 1 returns, received 0 instead`.
  Un salto relativo fuori portata si presenta così, senza dire quale salto né dove. È il difetto
  più fastidioso dei tre perché trasforma un errore di programma in un errore di toolchain
  apparente: la prima volta ho cercato il bug nella grammatica invece che nel mio `BRA`.

Il controllo di portata dei salti si applica solo ai simboli già risolti: un riferimento in
avanti vale zero nella prima passata, e controllarlo lì abortirebbe la compilazione di ogni
salto in avanti.

I vettori a `0xFFF8` sono scritti come `.dw reset, softint, reset, reset`, e gli immediati che
sono etichette usano la forma corta `#`: entrambe le cose richiedono la patch in
`../casmeleon-fix/`, senza la quale `.dw` deposita zeri al posto delle etichette e la selezione
automatica della forma fa slittare gli indirizzi di un byte.

## Come provare il Tiny BASIC

```sh
./casm -lang=rscpu.casm -endian=little tinybasic/tb.s
cd tinybasic && python3 ../tb_test.py tb.bin
```

Deve stampare `41/41 prove, 13/13 relazioni, 25/25 programmi`. Per usarlo a mano si alimenta `stdin` del simulatore, che
mappa la console su `0x8000` (dato) e `0x8002` (stato):

```python
import sim
c = sim.RSCPU(open('tb.bin','rb').read())
c.stdin = open('primi.bas','rb').read().replace(b'\n', b'\r') + b'RUN\r'
c.run(60_000_000)
print(bytes(c.stdout).decode())
```

## Come verificare le istruzioni singole

```sh
./casm -lang=rscpu.casm -endian=little optest/optest.s
cd optest && python3 optest.py
```

Deve stampare `19/19 istruzioni verificate`. Copre `NOT`, `NEG`, i cinque scorrimenti, `ADC`/`SBC` con
il carry in ingresso, `DNZ`/`DNZC` compreso il caso su zero, i quattro push e pop, le forme assolute
di `CH` e i trasferimenti `TCB`/`TBC` — cioè quello che nessuno dei quattro programmi esercita.

## Come rifare i sondaggi BASIC

```sh
for f in basic-probe/basic.s basic-probe/basic2.s basic-probe/basic3.s; do
  ./casm -lang=rscpu.casm -endian=little "$f" && python3 sim.py "${f%.s}.bin"
done
```

Tutti tre devono finire con `porta 0x8000 = A5`; `basic3` lascia inoltre le cifre ASCII di
`12345` a `0x0110` e la firma `0xCC` del dispatch a `0x0108`.
