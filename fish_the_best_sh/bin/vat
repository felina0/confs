#!/bin/sh
# Overcomplicated version of `cat` or `bat`

FILE="$1"

### Print mime type and mime encoding
MIME_INFO="$(file --mime --brief "$FILE")"
echo "$MIME_INFO"

### Print size on disk
du --total -h "$FILE" | tail -n1

### Word count for non-binary files
WC="wc --chars --bytes --words --lines | sed 's/^ *//' | numfmt --grouping --field=- --invalid=ignore"
echo "$MIME_INFO" | grep -q "binary$" \
    || echo "$(cat "$FILE" | bash -c "$WC") char byte word line" 

### Print filename, show escaped version if any unusual characters
ESCAPED="$(printf "%q\n" "$FILE")"
test "$ESCAPED" = "$FILE" || echo "$ESCAPED"
echo "$FILE"

### End of metadata, start of file contents
echo

### Preview image with viu if possible
command -v viu > /dev/null \
    && echo "$MIME_INFO" | grep -q '^image/' \
    && viu --static --width 40 "$FILE"

### Preview contents with hexdump for binary files, and cat for all others
MAX_BYTES=10000
MAX_LINES=1000
echo "$MIME_INFO" | grep -q "binary$" \
    && hexdump --one-byte-hex --one-byte-char --length "$MAX_BYTES" "$FILE" \
    || ( command -v bat > /dev/null \
        && bat --color always --decorations never --number --line-range ":$MAX_LINES" "$FILE" \
        || cat "$FILE" | head -n "$MAX_LINES" \
        )
