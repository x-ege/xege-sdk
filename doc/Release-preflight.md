# 26.12 release preflight (read-only candidate gate)

This process builds and checks artifacts, **not** a release. Never merge a PR,
push a version tag, create a public release, sign or upload to the website as
part of candidate acceptance. A future release decision requires separate
maintainer approval.

## Candidate integrity

- Pin the exact core SHA and submodule SHA in a clean source build. Prefer
  GitHub's merged artifact. If a local fallback is needed, preserve and verify
  the per-component CI artifact SHA/run IDs and local universal archive SHA in
  `component-provenance.json`; label the fallback, not a canonical hosted
  artifact. Never mix old version/commit libraries.
- Verify the SDK repository with `python3 scripts/sdk_artifacts.py verify`,
  run `python3 -m unittest discover -s tests -v`, and check a clean worktree.
- Run `./release.sh` in a clean, isolated SDK checkout. Check ZIP/7z against
  the emitted SHA256SUMS, extract each into a new directory, then run
  `python3 ege-26.12.0/scripts/sdk_artifacts.py verify` against each extracted
  archive. `sdk-build-info.json` records the actual SDK commit, source commit,
  source archive digest and pinned installer commit.
- Test the extracted package using `tests/consumer` as a standalone CMake
  project on Win32 x86/x64 (MSVC Release/Debug and x64 MinGW), macOS (Intel
  and arm64), and Linux x86_64 Cairo/Xlib. Actual native GUI must be checked
  separately, including resize/redraw/input/close. Configure the extracted
  consumer with `-DEGE_SDK_ENABLE_WINDOW_TESTS=ON` to exercise actual public
  window/callback reinitialization; run only on a real desktop or Linux Xvfb.
  The opt-in check fails if the desktop cannot be observed. Native headless
  consumers also run the degenerate bevel crop regression. Linux Wayland compatibility
  requires XWayland, not a native Wayland backend.
- Match the installer CI artifact's run and commit to the exact accepted SDK
  HEAD and pinned installer revision. Check the GitHub artifact digest and
  the executable SHA256SUMS. Run the installer smoke test only in a disposable
  Windows hosted runner; no actual user IDE writes. Verify an actual visible
  versioned application window, exact unpacked payload, isolated compiler
  install/upgrade/uninstall behavior, negative legacy targets, cleanup.
- Record all evidence, missing coverage, and each delivered candidate hash
  before requesting release approval.

## Separate official-release gate (future, not executed)

Read-only checks (substitute reviewed exact commits; these commands produce
no tag or release):

```bash
git ls-remote https://github.com/x-ege/xege.git refs/heads/master refs/tags/v26.12.0 'refs/tags/v26.12.0^{}'
git ls-remote https://github.com/x-ege/xege-sdk.git refs/heads/master refs/tags/v26.12.0 'refs/tags/v26.12.0^{}'
# In an isolated current clone of the core, after fetching master:
git merge-base --is-ancestor <reviewed-core-SHA> origin/master
# In an isolated current SDK clone, after fetching master:
git merge-base --is-ancestor <reviewed-sdk-SHA> origin/master
```

Both master ancestry checks must succeed after approved merges. A tag must
not already exist with a conflicting target. Any merge/rebase/squash that
changes the accepted source commit requires matching new provenance and
reverification of actual archives; pre-merge fallback files cannot be
renamed as the official artifact.

Core's tag workflow verifies the tag version against the source headers and
requires the tag to be reachable from `origin/master`. A validated tag push
can create a **draft** GitHub Release, so it is not a read-only test.
The SDK's tag workflow only builds a candidate Windows installer Actions
artifact; it does not publish a GitHub Release or the website. Verify the
tag-specific CI outputs and checksums before any separate publication action.
