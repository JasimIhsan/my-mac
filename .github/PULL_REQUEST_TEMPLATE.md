## What this changes

<!-- What and why, in a few sentences. -->

## How it was tested

- [ ] `xcodebuild test` passes
- [ ] Tried in the app (dry run first for anything that deletes)

## Safety checklist (for changes that delete files or run commands)

- [ ] Every path goes through `PathValidator` with the narrowest allowed folders
- [ ] New items have the right risk level (Safe / Caution / Danger) and a clear reason
- [ ] Tests cover what is offered and what is refused
