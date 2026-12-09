# Agent instructions

## Commit messages

Every commit must describe the full set of changes it contains. Do not use a single subject line for a multi-change commit and hide the other work in the diff.

- Subject: `type: ` plus one short imperative sentence naming the main goal of the commit. The type is what the release workflow reads.
- Body: a bullet list covering every feature, fix, UI change, documentation update, and test in the commit.
- When a commit contains multiple features, keep the subject as a summary and list every feature in the body.
- Do not omit small changes. Describe user-visible behavior, data migrations, and compatibility changes.
- Prefer splitting unrelated changes into separate commits.

The subject starts with a semver type, then the imperative sentence. A push to `main` tags the next release from that type. The tag is `vMAJOR.MINOR.PATCH`. The release workflow stamps `Info.plist` for the DMG and tags the pushed commit. It does not add a "Set version" commit.

- `feat: ...` increments minor and resets patch. `feat: Show clipboard image previews`
- `fix: ...` increments patch. `fix: Skip a duplicate paste`
- `chore:`, `docs:`, `refactor:`, `test:`, and `ci:` also increment patch, and still publish a release.
- A subject with `!` after the type, or a body line `BREAKING CHANGE:`, increments major and resets minor and patch.
- Several commits in one push use the highest change: major, then minor, then patch.
- A subject without a type is a patch. Put `[skip ci]` in the subject to push without a release.

`Info.plist` in git keeps the last version someone committed. The DMG and the GitHub tag carry the released version.

## Code signing

Release builds sign `Jfred.app` with one self-signed certificate, common name `Jfred Codesign`. The designated requirement is:

```text
identifier "dev.jim.jfred.local" and certificate leaf = H"e4bb0d4d89c4d6d1ab0c3617de5d88225c5a3910"
```

macOS stores Desktop, Documents, and Downloads consent against that requirement, not against the app name or the install path. `codesign --sign -` sets the requirement to the build's cdhash. Every GitHub Actions runner then produces a different identity, and each installed update asks for those folders again.

The leaf hash comes from the certificate. Importing the same certificate on every runner keeps the hash stable, including across version bumps. `scripts/codesign-app.sh` signs with it and checks the requirement. `scripts/build-app.sh` calls that script. The release workflow refuses to build a DMG when the certificate secrets are missing, so a release cannot silently fall back to an ad-hoc signature.

The private key is not in git.

- Local copy: `~/.config/jfred/codesign/jfred-codesign.p12`, with the password in `~/.config/jfred/codesign/password`. A local `scripts/build-app.sh` uses these files when they exist.
- Actions secrets: `JFRED_CODESIGN_P12` (base64 of the same `.p12`) and `JFRED_CODESIGN_PASSWORD`.

Do not generate a replacement certificate. A new certificate is a new leaf hash, and the next update asks for folder access again. The certificate is not an Apple Developer ID and the app is not notarized. Gatekeeper still treats a freshly downloaded copy as an unidentified developer; the in-app updater removes the quarantine attribute before it replaces `Jfred.app`. The updater runs `codesign --verify --deep --strict --test-requirement "=<designated requirement>"` on the downloaded app, and the swap script runs it again on the copied bundle. A build that is not signed with this certificate fails that check and is not installed. `UpdateSignature.requirement` in `Sources/JfredCore/AppUpdate.swift` and `release_requirement` in `scripts/codesign-app.sh` hold the requirement, and a test keeps them equal.

Example:

```text
feat: Rebuild workflows around Alfred object graphs

- Replace the flat action model with Alfred objects, connections and uidata
- Add Script Filter JSON/XML handling and graph execution
- Support multiple output connections and workflow-relative scripts
- Rework the Workflows pane, object palette and configuration sheets
- Fix disabled workflow styling and Configure Workflow behavior
- Add REA evidence, documentation and regression tests
```

## UI and visual refactoring

Jfred aims for a quiet, native macOS aesthetic inspired by Alfred. When refactoring or adding features to existing SwiftUI/AppKit views:

- **Preserve existing chrome when splitting or rewriting views**: Audit the prior implementation (`git show` / diff) and carry over spacing, alignment spacers, corner-radius clipping, shadows, icon tints, and contrast ratios unless the task explicitly calls for a visual redesign.
- **Avoid permanent toolbars and visual clutter**: Do not insert extra toolbars, debug strips, or permanent chrome between headers and canvases. Keep secondary actions in keyboard shortcuts and native `.contextMenu` menus; show transient indicators (such as zoom reset badges or validation toasts) only when active or away from defaults.
- **Use progressive disclosure for canvas affordances**: Keep idle nodes visually clean. Hide connection ports, branch labels, and editing handles by default, revealing lightweight controls only on hover or during an active drag/link gesture.
- **Keep compound elements visually unified and legible**: Clip attached elements (such as node notes) inside the parent card's rounded shape and border, and verify foreground/background text contrast on both light and dark surfaces.
- **Verify UI changes beyond unit tests**: Passing `swift test` does not catch visual regressions. Before finishing a view refactor, explicitly review the SwiftUI layout/styling diff against the previous version for spacing, alignment, clipping, contrast, and idle-state cleanliness.
