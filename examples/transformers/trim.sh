# Clipboard transformer: removes trailing spaces from every line.
# stdin: clipboard text, stdout: new text. Suggested include rule: text/*
#
# Try it: printf 'abc   \n' | /bin/bash examples/transformers/trim.sh

sed -E 's/[[:space:]]+$//'
