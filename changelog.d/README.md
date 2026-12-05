# Changelog notes

Each pull request that changes what people see or get adds one file here, named after its
branch or issue (for example `title-actions-173.md`), with the note for `CHANGELOG.md`: a
first line that says what changed in plain words, then `- **Bold name:** detail` bullets if
it needs them. No heading and no version: those come at release.

`tools/release-version.sh X.Y.Z` moves every note here into a new `## X.Y.Z` section of
`CHANGELOG.md` and removes the files, so open pull requests never touch the same lines.
