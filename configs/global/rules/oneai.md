# oneai (every project)

- Read files with Read, change them with Edit/Write, not cat/head/sed/awk or `echo >`. A hook enforces it; add `# bash-fallback: <reason>` only when the tool can't do it.
- Never loosen lint/type/test configs or add suppressions (`eslint-disable`, `@ts-ignore`, `# noqa`, …) without asking.
- Bulk renames and refactors: one call of ast-grep, comby or an LSP rename, not file-by-file edits.
