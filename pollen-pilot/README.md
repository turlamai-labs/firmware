# Folio publication adapter

Run the following from the book root with full Racket 9.3. The same Folio commit
is pinned in [CI](../.github/workflows/book-validation.yml).

```sh
git clone https://github.com/turlamai-labs/folio.git /tmp/firmware-folio
git -C /tmp/firmware-folio checkout --detach b4a1e6b612c9b0f3ce8017f2e8d9ff7a08b68086
export PLTUSERHOME=$(mktemp -d)
/tmp/firmware-folio/scripts/install
raco folio build
raco folio check
python3 -m http.server 8765 --directory dist
```

Use a new target with `raco folio --output <path> build` to rebuild while the
previous output is still present. The manuscript adapter owns the book's URLs
and editorial checks ([stage.rkt](stage.rkt), [verify.rkt](verify.rkt)).
Folio owns reading, styling, indexing and rendering.

The homepage directory uses Folio's `grouped-directory` and the book-owned
[directory.rktd](directory.rktd) outline: the prologue, six parts and the
appendices. Keep all 51 entries exactly once.

On Windows, install the locked toolchain without the bash installer:

```powershell
$env:PLTUSERHOME = Join-Path $env:TEMP "racket-folio"
raco pkg install --batch --no-docs --skip-installed --auto --catalog "file:///<folio>/locks/catalog/" pollen
racket <folio>/scripts/check-lock.rkt
raco pkg install --batch --no-docs --skip-installed --deps fail --link --name folio <folio>
raco folio build
raco folio check
```
