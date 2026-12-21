# Question packs

`questions.src.txt` is the source, one question per line. `build_questions.py` turns it into
`questions.v1.json`; `validate_questions.py` checks the result.

The built file is a resource of the `QuestionsCore` target and exists once, at
`ios/Packages/PondKit/Sources/QuestionsCore/Resources/questions.v1.json`. Run these from the
repository root:

```sh
BUILT=ios/Packages/PondKit/Sources/QuestionsCore/Resources/questions.v1.json
python3 docs/design/content/build_questions.py docs/design/content/questions.src.txt "$BUILT"
python3 docs/design/content/validate_questions.py "$BUILT"     # prints "OK: no errors"
```

To check that the built file is exactly what the source builds, without changing anything:

```sh
docs/design/content/check_built.sh     # prints "OK: ..." or a diff, and fails on a difference
```

`swift test --package-path ios/Packages/PondKit` makes a second, independent check: it reads the
source with the same rules and compares it with the bundled file, question by question
(`BundledContentTests`). It also checks the counts per pack and that no text is repeated.

Source format:

- `# id | title | blurb` starts a pack.
- `o1`, `o2`, `o3` start an open question of depth 1 to 3.
- `p1`, `p2`, `p3` start a pick; the text and its two options are separated by ` | `.

Ids are positional within a pack (`deep-015`). Once a build has shipped, only append to a pack:
inserting or reordering changes the ids of questions couples have already answered.

The validator expects exactly 9 packs and exactly 2 options per pick; adding a pack means editing
its first lines too.
