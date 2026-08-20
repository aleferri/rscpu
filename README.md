# RSCPU — progetto completo

Una ISA a 8/16 bit progettata da zero, con toolchain, simulatore, benchmark verificati e un
interprete Tiny BASIC funzionante. Tutti i numeri nei documenti sono misurati, non stimati: le
dimensioni vengono dagli indirizzi delle etichette prodotti dall'assemblatore, i cicli
dall'esecuzione nel simulatore.

## Documenti

| File | Cosa |
|---|---|
| `rscpu-isa.md` | la specifica, revisione 1.0: registri, memoria, 104 encoding, flag, interrupt, datapath, modello di temporizzazione, ABI, sketch del microcode |
| `rscpu-benchmarks.md` | verifica su tre algoritmi, profilo dei cicli, confronto con 8080, MCS-51 e 6809 |
| `rscpu-tinybasic.md` | il Tiny BASIC: cosa c'è, dimensioni, velocità, i bug incontrati |

## Codice

| Cartella | Cosa |
|---|---|
| `rscpu-toolchain/` | grammatica per casmeleon, generatore, simulatore, programma di test |
| `rscpu-toolchain/basic-probe/` | tre sondaggi di idoneità: moltiplicazione, divisione, dispatch, conversione decimale |
| `rscpu-toolchain/tinybasic/` | l'interprete, la sua regressione, un programma di esempio |
| `rscpu-toolchain/optest/` | copertura delle istruzioni che nessun programma esercita |

Le quattro correzioni all'assemblatore che sono state necessarie per arrivare fin qui — indirizzi
delle etichette dopo un cambio di lunghezza, `.db`/`.dw` con etichette, `.alias`, e i messaggi di
`.error` — **sono integrate a monte**, su `master` di casmeleon e di casmvm. Servono quelle versioni,
non i tag pubblicati.

## Da dove partire

Per capire la macchina: §1 e §3 della spec sono registri e formato istruzioni, §4 il set completo,
§8 il datapath con i costi in cicli.

Per vedere se funziona: `rscpu-benchmarks.md` §8 ha il profilo dei cicli e la resa misurata di ogni
aggiunta all'ISA, e `rscpu-tinybasic.md` è la prova più severa.

Per rifare tutto: `rscpu-toolchain/README.md` ha i comandi, incluse le versioni di casmeleon e
casmvm che servono.

## Stato

L'ISA è a 104 encoding e 68 mnemonici. Passano: i quattro programmi di prova, le 41 prove del BASIC, 13 relazioni e 25 programmi,
e le 19 verifiche di istruzione singola.

Cosa resta aperto è in §10 della spec e in §9 dei benchmark, in ordine di resa misurata: il
caricamento indicizzato che sostituisce l'indice (l'ultimo divario col 6809), il post-incremento come
opcode dedicati, un incrementer su `BP`, `MUL`/`DIV`, e un secondo registro byte.

Due voci di quella lista sono state chiuse in questa tornata. **`LDC` e `STC` assoluti** (`C6`, `C7`,
3 byte e 7 cicli) erano la lacuna che toccava ogni programma che parla con l'esterno. E **lo stack
profondo**: `F` è passato a 12 bit con `SP` nel nibble alto, 16 slot invece di 8, quattordici
disponibili al programma — verificati con quattordici chiamate annidate più un `SWI` al fondo. I tre
bit liberati nel byte basso di `F` aspettano un flag appiccicoso di overflow di stack, che chiuderebbe
il punto aperto §10.1.
