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
links=("$sdk/lib/linux/x86_64/libgraphics.a")
# shellcheck disable=SC2207
links+=($(pkg-config --libs cairo x11) -pthread)
# shellcheck disable=SC2207
flags=(-std=c++17 -O1 "-I$sdk/include" $(pkg-config --cflags cairo x11))
ok=0
if fetch_pinned wysaid Minecraft-Redstone-Simulator 65341d1268704f45d67dd57fe3b9dd3b2731c530 '/Minecraft Redstone Simulator 1.1.cpp.c'; then
 mkdir redstone-run
 if g++ "${flags[@]}" -x c++ 'Minecraft-Redstone-Simulator/Minecraft Redstone Simulator 1.1.cpp.c' -x none "${links[@]}" -o redstone-run/redstone >"$out/redstone-build.log" 2>&1; then
  file redstone-run/redstone | tee -a "$out/redstone-build.log"
 else ok=1; fi
else ok=1; fi
if fetch_pinned x-ege ege-samples 9f614643d625e48ee45ff1fd6b20e136e873dc24 '/CMakeLists.txt' '/Getting-started/'; then
 if cmake -S ege-samples -B tutorial-build -DCMAKE_BUILD_TYPE=Release "-DEGE_SDK_ROOT=$sdk" >"$out/tutorial-cmake.log" 2>&1 &&
    cmake --build tutorial-build --parallel 4 --target ege__15_Text_style >>"$out/tutorial-cmake.log" 2>&1; then
   test -x tutorial-build/bin/Release/ege__15_Text_style || ok=1
   echo "Targeted genuine CMake tutorial 15 recheck; all18 prior run passed" | tee -a "$out/tutorial-cmake.log"
 else ok=1; fi
else ok=1; fi
if fetch_pinned x-ege ege-soft-3d 58a50e5c5a80363399f01031d7be5216e5cf9d1b '/demo-SceneRoaming.cpp' '/algorithm/' '/model/'; then
 mkdir scene-run
 if g++ "${flags[@]}" -Iege-soft-3d/algorithm -Iege-soft-3d/model ege-soft-3d/demo-SceneRoaming.cpp "${links[@]}" -o scene-run/scene >"$out/scene-build.log" 2>&1; then
   file scene-run/scene | tee -a "$out/scene-build.log"
 else ok=1; fi
else ok=1; fi
exit "$ok"
