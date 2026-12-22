# Clipboard transformer that always fails, to see how the app reports errors.
# A non-zero exit code cancels the paste; stderr is shown in the popup.
#
# Try it: printf 'abc' | /bin/bash examples/transformers/fail.sh

cat > /dev/null
echo "${0} error: failing on purpose, CLIP_MIME=>${CLIP_MIME}< CLIP_PHASE=>${CLIP_PHASE}<" >&2
exit 3
