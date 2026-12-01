## Summary

<!-- What does this PR change, and why? Link the issue it closes. -->

Closes #

## Type of change

- [ ] Bug fix
- [ ] New feature
- [ ] Localization
- [ ] Documentation
- [ ] Build / CI
- [ ] Refactor

## Gate status

<!-- The delivery gate is the project's definition of "done". -->

```bash
python3 Scripts/loop_test.py
```

- [ ] All 17 checks pass locally
- [ ] `python3 Scripts/check_locales.py` passes (if strings changed)
- [ ] Screenshots updated under `TestResults/screenshots/` if the UI changed

## Safety checklist

- [ ] The change does not allow MoleDesk to execute a destructive `mo` command
- [ ] The change does not reimplement Mole's cleanup logic in Swift
- [ ] Any new path handling resolves symlinks and stays component-aware
- [ ] Any new user-visible string goes through `L10n` with a `LKey`, and all three locale packs
      are updated

## Testing notes

<!-- How did you verify this? Anything the reviewer should look at closely? -->
