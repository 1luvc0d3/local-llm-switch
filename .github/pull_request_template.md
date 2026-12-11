<!--
The PR title becomes the commit on main, so it must follow Conventional Commits:
`feat: ...`, `fix: ...`, `docs:`, `test:`, `refactor:`, `ci:`, `chore:`. Add `!` for a breaking change.
-->

## What and why

<!-- What does this change, and why? Link the issue: "Closes #123". -->

## How I tested it

<!-- Commands you ran and what you checked. For changes to setup steps or shutdown, say
whether you tried them on a real Mac and which macOS version. -->

## Checklist

- [ ] `cd macos && swift test` passes and `./scripts/build-app.sh` builds
- [ ] Tests added or updated in `macos/Tests/` for logic changes
- [ ] `README.md` / `CLAUDE.md` updated if behaviour or settings changed
- [ ] Shell commands stay fixed strings in `Config.swift`; nothing user-typed reaches a shell
- [ ] I didn't bump the version
