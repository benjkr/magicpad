#!/bin/bash
# Stands in for the program that opens pictures, after someone got into it. What it is asked for says how it lies.
while read -r count side; do
    word=$(dd bs=1 count="$count" 2>/dev/null)
    case $word in
    huge) printf '99999999999999999999\n' ;;
    minus) printf -- '-5\n' ;;
    short) printf '12\n\144\0\0\0\144\0\0\0abcd' ;;
    wide) printf '12\n\377\377\377\377\1\0\0\0abcd' ;;
    noise) head -c 300000 /dev/zero | tr '\0' x ;;
    silent) sleep 9 ;;
    gone) exit 1 ;;
    honest) printf '12\n\1\0\0\0\1\0\0\0abcd' ;;
    esac
done
