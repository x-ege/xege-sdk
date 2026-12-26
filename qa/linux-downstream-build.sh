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
ok=0
for project in SchulteGrid HuaRongRoad; do
 case "$project" in
   SchulteGrid) sha=a5ae79a4c67c3c6d46581e938cd7ee28757db25d; source='SchulteGrid 0.5.cpp.c';;
   HuaRongRoad) sha=c3434e791c169e6312b2323a442557eef284bc52; source='HuaRongRoad 0.11b.cpp.c';;
 esac
 if fetch_pinned wysaid "$project" "$sha" '/CMakeLists.txt' '/native_desktop.hpp' "/$source" &&
    cmake -S "$project" -B "$project-build" -DCMAKE_BUILD_TYPE=Release "-DEGE_SDK_DIR=$sdk" >"$out/$project-build.log" 2>&1 &&
    cmake --build "$project-build" --parallel 4 >>"$out/$project-build.log" 2>&1; then
    file "$project-build/$project" | tee -a "$out/$project-build.log"
 else ok=1; fi
done
exit "$ok"
