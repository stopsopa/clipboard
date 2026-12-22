# Clipboard transformer: converts text to upper case.
# stdin: clipboard text, stdout: new text. Suggested include rule: text/*
#
# Try it: printf 'abc' | /bin/bash examples/transformers/uppercase.sh

LC_ALL="en_US.UTF-8" awk 'NR > 1 { printf "\n" } { printf "%s", toupper($0) }'
