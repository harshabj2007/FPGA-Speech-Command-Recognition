#!/usr/bin/env bash
set -Eeuo pipefail
cd -- "$(dirname -- "$0")"
if command -v latexmk >/dev/null; then
    latexmk -pdf -interaction=nonstopmode -halt-on-error -file-line-error -outdir=build main.tex
elif command -v pdflatex >/dev/null; then
    mkdir -p build
    pdflatex -interaction=nonstopmode -halt-on-error -file-line-error -output-directory=build main.tex
    pdflatex -interaction=nonstopmode -halt-on-error -file-line-error -output-directory=build main.tex
else
    echo "Missing TeX compiler. Install TeX Live (see README.md)." >&2
    exit 1
fi
test -s build/main.pdf
printf 'Built %s\n' "$PWD/build/main.pdf"
