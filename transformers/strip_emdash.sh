# Clipboard transformer: replaces every em dash (—) with a plain hyphen (-).
# Why: texts written by AI models are full of em dashes, which most people never type.
# stdin: clipboard text, stdout: new text. Suggested include rule: text/*
#
# Spaces around the dash stay as they are:
#   printf 'one — two—three\n' | /bin/bash transformers/strip_emdash.sh    # one - two-three
#
# LC_ALL=C: sed then works on bytes, so it doesn't stop on text which is not valid UTF-8,
# and it doesn't depend on the locale of the app which runs it (apps have none set).

LC_ALL=C sed 's/—/-/g'
