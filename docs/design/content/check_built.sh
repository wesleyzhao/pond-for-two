#!/bin/sh
# Checks that the question file bundled in QuestionsCore is exactly what build_questions.py
# makes from questions.src.txt. Changes nothing: the rebuild goes to a temporary file.
#
#   docs/design/content/check_built.sh
set -eu

here=$(cd "$(dirname "$0")" && pwd)
built="$here/../../../ios/Packages/PondKit/Sources/QuestionsCore/Resources/questions.v1.json"
rebuilt=$(mktemp)
trap 'rm -f "$rebuilt"' EXIT

python3 "$here/build_questions.py" "$here/questions.src.txt" "$rebuilt" >/dev/null
if diff -u "$built" "$rebuilt"; then
    echo "OK: the bundled questions.v1.json matches questions.src.txt"
else
    echo "The bundled questions.v1.json is not what questions.src.txt builds. See the README next to this script." >&2
    exit 1
fi
