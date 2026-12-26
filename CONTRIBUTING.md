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

<!-- patuh:conventions begin -->

## Conventions every commit and issue here follows

Generated from [conventions.json](https://github.com/irvan-putra/patuh/blob/main/conventions.json) by `tools/conventions_doc.py`. Do not edit this section by hand: patuh fails a repository whose copy has drifted.

### The commit subject

`<type>: <what changed> (#12)` - the kind of work, then the change in a few words, then the issue number it belongs to.

- Types: `bug`, `feature`, `test`, `docs`, `chore`, `refactor`.
- A commit that cannot carry the number in its subject links the issue in its body.
- The issue exists before the work starts, and the work stays on the issue it names.

### The issue body

Four lines at the top, then the detail:

```
Type: bug
From: where this came from, with the date
Why later: what has to happen first, or Standalone: yes
Follows: #12
```

- `Type:` one of `bug`, `feature`, `test`, `docs`, `chore`, `refactor`.
- `From:` who asked and when, in his words where they exist.
- `Why later:` what has to happen first, or `Follows: #N` when it continues another issue; `Standalone: yes` when it waits on nothing.

### How a claim is supported

Every issue carries at least one of these, on its own line:

- `MEASURED: <claim> - <source>` - it was measured, and the source is named and required.
- `ARGUED: <claim>` - it rests on an argument, and the argument is in the body.
- `ASSUMED: <claim>` - it rests on an assumption.

An assumption is never the only support: an issue carried by `ASSUMED` alone is not support.

### The identity a commit carries

Every commit here is authored and committed by `irvan-putra <irvan.putra@gmail.com>`. Nothing else: an address nobody here owns is refused by the push guard and by patuh's identity check, and a commit that carries one is rewritten.

<!-- patuh:conventions end -->
