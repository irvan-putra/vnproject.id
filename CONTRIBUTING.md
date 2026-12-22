# Adding a contributor

`CONTRIBUTORS` at the root is the list of people whose commits this repository
carries, and two checks read it: the push guard in `ci/push.sh` and patuh's
identity check both allow an address written there, and refuse one nobody wrote.
So a pull request from someone new needs one entry added before it merges.

1. Before merging, the maintainer, or an agent acting for him, adds the entry to
   `CONTRIBUTORS` in the file's shape: `N:` the name their commits carry, `E:`
   the address they carry, `D:` what they contributed and where the record of it
   is, which is the pull request. That commit goes on `main`.
2. Where the repository carries `tools/pii_allow.json`, this is also the moment
   to decide whether the address goes into it. The personal-data check refuses
   every address that file does not allow, and a recorded contributor's address
   is published the moment it lands, so it is his call, not a step to automate.
3. The merge then lands green.

If that step is skipped, the push that carries their work is red on the identity
gate, and `.github/workflows/contributors.yml` records the author from that push
in its own follow-up commit, so the next push is green. That is the backstop, not
the normal path: it works, and it costs a red run and a two-commit trail where one
entry before the merge would have done.
