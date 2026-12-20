# Margin Anywhere

This is the standalone macOS companion. Source and build instructions are in mac/. Keep generated builds, private notes, signing credentials and secrets out of Git.

- Never run Qwen on the owner's Mac, including for tests. Keep it excluded from the companion.
- Commit as IshaanVa <ishaan.vasudeva8@gmail.com>. Use branches for risky changes.
- Keep only one live build of local.margin.anywhere on a Mac. Avoid opening a second copy from another checkout. Use a different test identifier for separate fixtures.
- Build with mac/build.sh. Verify the signature and test the pane at desktop and narrow widths. Be explicit about which macOS permissions were tested.
