Veyra — Quickshell config for Niri and Hyprland.

one QML shell using quickshell for frontend, and veyra rust backend implementation.

## Commands
- Start the shell with `veyra` (the rust binary in `veyra/`; it execs quickshell
  with this config). `veyra --help` lists the internal modes.
- Do not try to test qml code by running `qs` or `quickshell`, if there is an error in QML load and code, human will test and report you the bug/error/warn, unless explicitly told.
- Build veyra with `cd veyra && cargo build --release` after you finished rust side changes, then if it returns any error or warning, fix it, then rebuild it until there is no errors and warnings left.
- You must not test the qml and quickshell code, unless explicitly told, and if you told to test, you can debug the logic using `console.log`
- Before implementing a new feature, check the quickshell docs in https://quickshell.org/docs/v0.3.2/types/, and see how things work.

## Architect
- Use components, create components, when needed, this is a component based project, we write components for everything possible to make sure we do not repeat same codes.
- Every backend implementation must be on veyra side
- We aim to have performance focused, optimized ram usage, and quick responses,
- Everything must be deleted from ram, when we dont need it anymore, like contents of a panel.

## Graph
`graphify-out/graph.json` indexes this repo: every `.qml` (mapped to the JS grammar
by `.graphifyrc`), the veyra Rust sources, and the docs. Answer "where is X",
"how does X work", "what calls Y" from it first — `graphify query "<question>"`
returns the files and lines, `graphify path "A" "B"` the hop between them. Grep
once the graph has named the file. After editing code run `graphify update .` so
the next query stays true.
