#!/usr/bin/env bash
set -uo pipefail
: "${GITHUB_ACTIONS:?disposable runner required}"
sdk="$PWD"
work="$RUNNER_TEMP/xege-linux-downstream"
out="$PWD/qa-evidence"
mkdir -p "$work" "$out"
cd "$work"
fetch_pinned() {
 local owner="$1" repo="$2" sha="$3"; shift 3
 mkdir "$repo"
 git -C "$repo" init -q
 git -C "$repo" remote add origin "https://github.com/$owner/$repo.git"
 git -C "$repo" -c core.hooksPath=/dev/null fetch -q --depth=1 --filter=blob:none origin "$sha" || return 1
 git -C "$repo" sparse-checkout init --no-cone
 printf '%s\n' "$@" | git -C "$repo" sparse-checkout set --no-cone --stdin
 git -C "$repo" -c core.hooksPath=/dev/null checkout -q --detach FETCH_HEAD || return 1
 test "$(git -C "$repo" rev-parse HEAD)" = "$sha"
}
fetch_pinned wysaid Sudoku 2d8324474ae51ef167c85b483b40d20c4bd6a0d1 '/CMakeLists.txt' '/Sudoku.cpp' &&
    cmake -S Sudoku -B Sudoku-build -DCMAKE_BUILD_TYPE=Release "-DEGE_SDK_DIR=$sdk" >"$out/Sudoku-build.log" 2>&1 &&
    cmake --build Sudoku-build --parallel 4 >>"$out/Sudoku-build.log" 2>&1 &&
    file Sudoku-build/Sudoku | tee -a "$out/Sudoku-build.log"
