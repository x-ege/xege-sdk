#!/usr/bin/env python3
"""Import a pinned, verified XEGE core ZIP and validate/stage SDK builds."""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import struct
import subprocess
import tempfile
import tarfile
import zipfile

ROOT = Path(__file__).resolve().parent.parent
VERSION = "27.01.0"
MANIFEST = "artifact-provenance.json"
COMPONENTS = "component-provenance.json"
PAYLOAD = ("include", "lib", "demo", "version.txt", "source-commit.txt", "source-submodules.txt",
           "LICENSE", "THIRD_PARTY_NOTICES.md", "licenses", "source")
WINDOWS = ("msvc", "mingw64", "codeblocks", "redpanda", "clion", "mingw-w64-debian")
MINGW = tuple(x for x in WINDOWS if x != "msvc")
FIXED_COMPILERS = {"codeblocks":"14.2.0", "clion":"13.1.0", "redpanda":"11.4.0"}
REQUIRED = {
    "lib/msvc/x64/graphics.lib": "coff64", "lib/msvc/x64/graphicsd.lib": "coff64",
    "lib/msvc/x86/graphics.lib": "coff32", "lib/msvc/x86/graphicsd.lib": "coff32",
    "lib/mingw64/libgraphics.a": "coff64", "lib/codeblocks/libgraphics.a": "coff64",
    "lib/redpanda/libgraphics.a": "coff64", "lib/clion/libgraphics.a": "coff64", "lib/mingw-w64-debian/libgraphics.a": "coff64",
    "lib/macOS/libgraphics.a": "universal", "lib/linux/x86_64/libgraphics.a": "elf64",
}
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
CORE_REPO = "x-ege/xege"
CORE_TAG = f"v{VERSION}"
CORE_WORKFLOW = ".github/workflows/release.yml"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def digest(path):
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def archive_objects(data):
    require(data.startswith(b"!<arch>\n"), "not a static ar archive")
    pos = 8
    while pos < len(data):
        header = data[pos:pos + 60]
        require(len(header) == 60 and header[58:60] == b"`\n", "invalid archive member")
        name = header[:16].rstrip(b" ")
        size = int(header[48:58].strip())
        require(size >= 0 and pos + 60 + size <= len(data), "truncated archive member")
        body = data[pos + 60:pos + 60 + size]
        pos += 60 + size + size % 2
        if name.startswith(b"#1/"):
            n = int(name[3:])
            require(n <= len(body), "invalid BSD archive name")
            name, body = body[:n].rstrip(b"\x00"), body[n:]
        if name in (b"/", b"//", b"/SYM64/") or name.startswith(b"__.SYMDEF"):
            continue
        yield body


def verify_archive(data, kind):
    if kind == "universal":
        require(data[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"), "macOS library not universal Mach-O")
        wide = data[3] == 0xBF
        count = struct.unpack_from(">I", data, 4)[0]
        entry = struct.Struct(">IIQQII" if wide else ">IIIII")
        require(0 < count <= 16 and 8+count*entry.size <= len(data), "invalid fat archive table")
        slices = set()
        intervals = []
        for i in range(count):
            cpu, _, offset, size, *_ = entry.unpack_from(data, 8+i*entry.size)
            require(size > 0 and offset >= 8+count*entry.size and offset+size <= len(data), "invalid fat slice")
            require(all(offset >= e or offset+size <= s for s,e in intervals), "overlapping fat slices")
            intervals.append((offset,offset+size))
            require(cpu in (0x01000007, 0x0100000C) and cpu not in slices, "unexpected or duplicate macOS architecture")
            verify_archive(data[offset:offset+size], "macho-x64" if cpu == 0x01000007 else "macho-arm64")
            slices.add(cpu)
        require(slices == {0x01000007, 0x0100000C}, "both arm64 and x86_64 macOS slices required")
        return
    count = 0
    for obj in archive_objects(data):
        count += 1
        if kind == "elf64":
            good = len(obj)>=20 and obj[:6] == b"\x7fELF\x02\x01" and obj[16:20] == b"\x01\x00\x3e\x00"
        elif kind.startswith("macho-"):
            cpu = 0x01000007 if kind == "macho-x64" else 0x0100000C
            good = len(obj)>=16 and obj[:4]==b"\xcf\xfa\xed\xfe" and struct.unpack_from("<I",obj,4)[0]==cpu and struct.unpack_from("<I",obj,12)[0]==1
        else:
            machine = b"\x64\x86" if kind == "coff64" else b"\x4c\x01"
            # Ordinary COFF object or bigobj anonymous-object header.
            good = (len(obj)>=20 and obj[:2]==machine) or (len(obj)>=56 and obj[:4]==b"\x00\x00\xff\xff" and obj[6:8]==machine)
        require(good, f"archive contains a non-{kind} object")
    require(count > 0, "archive has no object members")


def safe_zip_extract(source, dest):
    with zipfile.ZipFile(source) as z:
        require(len(z.infolist()) <= 20000 and sum(m.file_size for m in z.infolist()) <= 2*1024**3, "archive exceeds SDK extraction limits")
        seen = set()
        for m in z.infolist():
            p = PurePosixPath(m.filename)
            require(not p.is_absolute() and ".." not in p.parts and bool(p.parts) and not any(":" in x or "\\" in x for x in p.parts), f"unsafe archive path: {m.filename}")
            key = str(p).casefold()
            require(key not in seen, f"duplicate archive path: {m.filename}")
            seen.add(key)
            mode = m.external_attr >> 16
            require(stat.S_IFMT(mode) in (0, stat.S_IFREG, stat.S_IFDIR), f"unsupported archive entry: {m.filename}")
            target = dest.joinpath(*p.parts)
            if m.is_dir():
                target.mkdir(parents=True, exist_ok=True)
            else:
                target.parent.mkdir(parents=True, exist_ok=True)
                with z.open(m) as f, target.open("xb") as out:
                    shutil.copyfileobj(f, out)
    if (dest/"include").is_dir():
        return dest
    children = list(dest.iterdir())
    require(len(children)==1 and children[0].is_dir(), "expected one enclosing SDK directory or a flat SDK ZIP")
    return children[0]


def check_legal_payload(root, commit, package_version=VERSION):
    license_path=root/"LICENSE"
    require(license_path.is_file() and "GNU LESSER GENERAL PUBLIC LICENSE" in license_path.read_text(encoding="utf-8")
            and "Version 2.1" in license_path.read_text(encoding="utf-8"), "missing LGPL-2.1 license text")
    notice=root/"THIRD_PARTY_NOTICES.md"
    require(notice.is_file() and notice.stat().st_size>0, "missing third-party notices")
    for name in ("ccap-MIT.txt","stb-MIT-or-public-domain.txt","sdefl-sinfl-MIT-or-public-domain.txt","AGPL-3.0.txt"):
        f=root/"licenses"/name
        require(f.is_file() and f.stat().st_size>0, f"missing third-party license text: {name}")
    source=root/"source"/f"xege-{package_version}-source.tar.gz"
    require(source.is_file() and source.stat().st_size>0, "missing corresponding source archive")
    # Inspect without extracting or following links. The source tree may contain
    # benign git-tracked symlinks, but links must stay inside its root.
    with tarfile.open(source, "r:gz") as tar:
        members=tar.getmembers()
        require(0<len(members)<=20000 and sum(m.size for m in members)<=2*1024**3,
                "corresponding source archive exceeds limits")
        roots=set()
        for m in members:
            path=PurePosixPath(m.name)
            require(path.parts and not path.is_absolute() and ".." not in path.parts, "unsafe corresponding source archive path")
            roots.add(path.parts[0])
            require(m.isfile() or m.isdir() or m.issym(), "unsupported corresponding source archive entry")
            if m.issym():
                link=PurePosixPath(m.linkname)
                depth=len(path.parts)-1
                require(not link.is_absolute(), "unsafe source symlink")
                for part in link.parts:
                    depth += -1 if part==".." else 1
                    require(depth>=1, "unsafe source symlink")
        require(len(roots)==1, "expected one corresponding source archive root")
        prefix=next(iter(roots))
        def read(name):
            f=tar.extractfile(f"{prefix}/{name}")
            require(f is not None, f"missing corresponding source {name}")
            return f.read()
        require(read("LICENSE")==license_path.read_bytes(), "source and distributed license differ")
        require(read("source-commit.txt").decode().strip()==commit, "corresponding source commit mismatch")
        require(read("source-submodules.txt").decode().splitlines()==(root/"source-submodules.txt").read_text().splitlines(),
                "corresponding source submodules mismatch")
        require(read("3rdparty/ccap/LICENSE")== (root/"licenses"/"ccap-MIT.txt").read_bytes(),
                "ccap source and distributed license differ")
        require(len(read("src/random.cpp"))>0 and len(read("CMakeLists.txt"))>0,
                "incomplete corresponding source")


def check_toolchains(root):
    for name in MINGW:
        directory=root/"lib"/name
        profile=json.loads((directory/"toolchain.json").read_text())
        version=profile.get("compiler_version","")
        version_pattern=r"[0-9]+(?:\.[0-9]+){0,2}-(?:win32|posix)" if name=="mingw-w64-debian" else r"[0-9]+\.[0-9]+\.[0-9]+"
        require(re.fullmatch(version_pattern,version) or (name=="mingw-w64-debian" and re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+",version)), f"invalid compiler version: {name}")
        require((directory/"compiler-version.txt").read_text().strip()==version, f"compiler metadata mismatch: {name}")
        if name in FIXED_COMPILERS:
            require(version==FIXED_COMPILERS[name], f"wrong compiler for {name}: expected {FIXED_COMPILERS[name]}, got {version}")
            require(HEX64.fullmatch(profile.get("source_archive_sha256","")), f"missing compiler distribution hash: {name}")
            require(profile.get("target")=="x86_64-w64-mingw32" and profile.get("thread_model")=="posix"
                    and profile.get("crt")=="msvcrt" and profile.get("exception_model")=="seh",
                    f"wrong fixed compiler ABI profile: {name}")
        require(str(profile.get("target","")).startswith("x86_64-w64-mingw32"), f"wrong target for {name}")
        for key in ("thread_model","crt","exception_model","mingw_w64_version","compiler_verbose"):
            require(bool(profile.get(key)), f"missing {key} in toolchain {name}")
        for filename,key in (("compiler-target","target"),("thread-model","thread_model"),("crt","crt"),("exception-model","exception_model")):
            require((directory/f"{filename}.txt").read_text().strip()==profile[key],
                    f"compiler profile mismatch: {name}/{filename}")
        require(profile["crt"] in ("ucrt","msvcrt") and profile["exception_model"] in ("seh","sjlj","dwarf"),
                f"unknown ABI profile for {name}")



def check_header_version(header, file, version):
    values=[]
    for field in ("MAJOR","MINOR","PATCH"):
        m=re.search(r"^\s*#define\s+EGE_VERSION_"+field+r"\s+(\d+)\b",header,re.M)
        require(m, f"missing version macro in {file}")
        value=m.group(1)
        require(value==str(int(value)), f"noncanonical decimal version macro in {file}: {field}")
        values.append(int(value))
    # The public calendar month is zero-padded, but the C++ macro is a
    # canonical decimal integer (historically 24.04 uses minor 4).
    major,minor,patch=values
    require(f"{major}.{minor:02d}.{patch}"==version, f"header version mismatch: {file}")
    public=re.search(r'^\s*#define\s+EGE_VERSION\s+"([^"]+)"',header,re.M)
    expected_public=version if patch else version.rsplit(".",1)[0]
    require(public and public.group(1)==expected_public, f"public header version mismatch: {file}")


def check_payload(root, commit, package_version=VERSION):
    require(HEX40.fullmatch(commit), "source commit must be a full lowercase Git SHA")
    for item in PAYLOAD:
        require((root/item).exists(), f"missing package path: {item}")
    require((root/"source-commit.txt").read_text().strip()==commit, "archive source commit does not match requested commit")
    submodules = (root/"source-submodules.txt").read_text().splitlines()
    # git submodule status uses a leading space for matching checkout and '-' for
    # uninitialized pinned source. '+' (mismatch) and 'U' (conflict) are rejected.
    require(submodules and all(re.fullmatch(r"[ -][0-9a-f]{40}\s+\S+(?:\s+.*)?", line) for line in submodules), "invalid source-submodules provenance")
    require(any(re.match(r"[ -][0-9a-f]{40}\s+3rdparty/ccap(?:\s|$)", line) for line in submodules), "missing pinned ccap submodule provenance")
    require((root/"version.txt").read_text().strip()==package_version, "archive version mismatch")
    check_legal_payload(root,commit,package_version)
    check_toolchains(root)
    for file in ("ege.h", "ege.zh_CN.h"):
        header=(root/"include"/file).read_text(encoding="utf-8-sig")
        check_header_version(header,file,VERSION)
    for path,kind in REQUIRED.items():
        target=root/path
        require(target.is_file(), f"missing required artifact {path}")
        try:
            verify_archive(target.read_bytes(), kind)
        except (ValueError,struct.error) as exc:
            raise ValueError(f"{path}: {exc}") from exc


def check_components(root, commit):
    p=root/COMPONENTS
    if not p.exists():
        return
    manifest=json.loads(p.read_text())
    require(manifest.get("version")==VERSION and manifest.get("source_commit")==commit and manifest.get("candidate_only") is True,
            "invalid fallback component provenance")
    records={}
    for record in manifest.get("components", []):
        path=record.get("path")
        require(isinstance(path,str) and path not in records and record.get("source_commit")==commit and HEX64.fullmatch(record.get("file_sha256","")),
                "invalid fallback component record")
        records[path]=record
    for path in REQUIRED:
        require(path in records and records[path]["file_sha256"]==digest(root/path),
                f"fallback component SHA mismatch: {path}")


def file_hashes(root):
    files={}
    for name in (*PAYLOAD, *((COMPONENTS,) if (root/COMPONENTS).exists() else ())):
        p=root/name
        for f in ([p] if p.is_file() else sorted(p.rglob("*"))):
            require(not f.is_symlink(),f"symlink in SDK: {f}")
            if f.is_file():
                files[f.relative_to(root).as_posix()]=digest(f)
    return files


def gh_api(endpoint):
    return json.loads(subprocess.run(["gh", "api", "--hostname", "github.com", endpoint],
                                     check=True, text=True, stdout=subprocess.PIPE).stdout)


def check_formal_provenance(manifest, root):
    require("candidate_only" not in manifest or type(manifest["candidate_only"]) is bool, "invalid candidate marker")
    formal = "official_run_id" in manifest or "source_tag" in manifest or manifest.get("candidate_only") is False
    if formal:
        require(manifest.get("candidate_only") is False and manifest.get("source_tag")==CORE_TAG
                and type(manifest.get("official_run_id")) is int and manifest["official_run_id"]>0
                and "source_archive_version" not in manifest and not (root/COMPONENTS).exists(),
                "invalid formal provenance (dev/fallback inputs are candidate-only)")
    return formal


@contextmanager
def official_archive(run_id, commit, sha):
    """Resolve and download the exact successful official tag artifact, not latest."""
    require(type(run_id) is int and run_id>0, "official workflow run ID must be positive")
    require(HEX40.fullmatch(commit), "source commit must be a full lowercase Git SHA")
    require(HEX64.fullmatch(sha), "archive SHA-256 must be a full lowercase hex digest")
    repo=f"repos/{CORE_REPO}"
    ref=gh_api(f"{repo}/git/ref/tags/{CORE_TAG}")
    require(ref.get("ref")==f"refs/tags/{CORE_TAG}", "wrong official tag ref")
    target=ref["object"]
    # Support both lightweight and annotated tags (including nested tags).
    for _ in range(8):
        if target.get("type")!="tag": break
        require(HEX40.fullmatch(target.get("sha", "")), "invalid annotated tag object")
        target=gh_api(f"{repo}/git/tags/{target['sha']}")["object"]
    require(target.get("type")=="commit" and target.get("sha")==commit,
            "official tag does not resolve to requested core commit")
    run=gh_api(f"{repo}/actions/runs/{run_id}")
    require(run.get("id")==run_id and run.get("head_sha")==commit and run.get("head_branch")==CORE_TAG
            and run.get("event")=="push" and run.get("status")=="completed" and run.get("conclusion")=="success"
            and run.get("head_repository",{}).get("full_name")==CORE_REPO
            and run.get("path") in (CORE_WORKFLOW,f"{CORE_WORKFLOW}@refs/tags/{CORE_TAG}"),
            "not a successful official core tag release workflow")
    jobs=gh_api(f"{repo}/actions/runs/{run_id}/jobs?filter=latest&per_page=100")
    require(jobs.get("total_count")==len(jobs.get("jobs",[])), "incomplete official run job list")
    require(any(j.get("name")=="Publish Draft Release (validated tag only)" and j.get("conclusion")=="success"
                for j in jobs["jobs"]), "official draft publication job did not succeed")
    with tempfile.TemporaryDirectory(prefix="ege-official-") as tmp:
        subprocess.run(["gh", "run", "download", str(run_id), "--repo", f"github.com/{CORE_REPO}",
                        "--name", f"ege-release-{VERSION}", "--dir", tmp], check=True)
        archive=Path(tmp)/f"ege-{VERSION}.zip"
        require(archive.is_file() and digest(archive)==sha, "official workflow ZIP SHA-256 mismatch")
        yield archive


def verify_formal_origin(root, manifest):
    require(check_formal_provenance(manifest, root), "formal packaging requires an official core tag import")
    with official_archive(manifest["official_run_id"],manifest["source_commit"],manifest["archive_sha256"]) as archive:
        with tempfile.TemporaryDirectory(prefix="ege-official-extract-") as tmp:
            source=safe_zip_extract(archive,Path(tmp))
            check_payload(source,manifest["source_commit"])
            require(not (source/COMPONENTS).exists(), "fallback core archive cannot be formal")
            # The importer projects only the canonical libraries; raw toolchain
            # directories in the official core ZIP are intentionally not shipped.
            allowed=set(WINDOWS)|{"macOS","linux"}
            expected={path:sha for path,sha in file_hashes(source).items()
                      if not path.startswith("lib/") or path.split("/")[1] in allowed}
            require(expected==manifest["files"], "formal SDK payload does not match official core ZIP")


def verify_tree(root):
    m=json.loads((root/MANIFEST).read_text())
    require(m.get("version")==VERSION and HEX64.fullmatch(m.get("archive_sha256", "")), "invalid provenance manifest")
    formal=check_formal_provenance(m,root)
    if "source_archive_version" in m:
        dev_base=VERSION[:-2] if VERSION.endswith(".0") else VERSION
        require(m.get("candidate_only") is True and
                m["source_archive_version"]==f"{dev_base}-dev-{m['source_commit'][:7]}",
                "invalid dev candidate provenance")
    check_payload(root,m.get("source_commit", ""))
    check_components(root,m["source_commit"])
    # Prevent stale binaries, even if a user copied over a previously checked SDK.
    allowed=set(WINDOWS)|{"macOS","linux"}
    require(set(p.name for p in (root/"lib").iterdir()) <= allowed,"unexpected legacy library directory")
    observed = {p.relative_to(root).as_posix() for p in (root/"lib").rglob("*") if p.is_file() and p.suffix.lower() in (".a", ".lib")}
    require(observed == set(REQUIRED), "unexpected or missing static archive in verified SDK")
    require(file_hashes(root)==m.get("files"), "SDK files differ from verified artifact manifest")
    # Local archive builds add a record of the exact SDK and installer revision.
    # It is included in the archive SHA, not in the imported core payload hashes.
    build_info=root/"sdk-build-info.json"
    if build_info.is_file():
        info=json.loads(build_info.read_text())
        require(info.get("candidate_only") is (not formal) and info.get("version")==VERSION
                and info.get("source_commit")==m["source_commit"]
                and info.get("source_archive_sha256")==m["archive_sha256"]
                and HEX40.fullmatch(info.get("sdk_commit",""))
                and HEX40.fullmatch(info.get("installer_commit","")),
                "archive build provenance does not match imported SDK")
        if formal:
            require(info.get("source_tag")==m["source_tag"] and info.get("official_run_id")==m["official_run_id"],
                    "archive build provenance does not match official run")
    return m


def import_zip(archive, sha, commit, root, allow_dev_candidate=False, formal_run_id=None):
    require(HEX64.fullmatch(sha),"archive SHA-256 must be a full lowercase hex digest")
    require(digest(archive)==sha,"archive SHA-256 mismatch")
    require(not (allow_dev_candidate and formal_run_id is not None), "formal import cannot allow dev candidates")
    # Make no SDK modifications until all validation is complete.
    status=subprocess.run(["git","-C",str(root),"status","--porcelain","--",*PAYLOAD,MANIFEST,COMPONENTS],check=True,text=True,stdout=subprocess.PIPE)
    require(not status.stdout.strip(),"SDK payload has local edits; preserve or commit them before import")
    with tempfile.TemporaryDirectory(prefix=".sdk-import-",dir=root.parent) as tmp:
        tmp=Path(tmp)
        extracted=tmp/"extracted"; extracted.mkdir()
        src=safe_zip_extract(archive,extracted)
        # Current core optionally emits VS2019/VS2022 raw toolchain directories.
        # Canonical SDK only carries supported artifacts, with no old-version fallback.
        # An artifact-only master push uses the public header version without
        # a zero patch and a commit-specific dev suffix. Verify that exact
        # suffix before normalizing only the SDK's display version and the
        # corresponding-source archive filename. Original archive SHA and
        # full source commit remain unchanged; no binary is relabeled.
        require(HEX40.fullmatch(commit), "source commit must be a full lowercase Git SHA")
        input_version=(src/"version.txt").read_text().strip()
        dev_base=VERSION[:-2] if VERSION.endswith(".0") else VERSION
        expected_dev=f"{dev_base}-dev-{commit[:7]}"
        require(input_version == VERSION or (allow_dev_candidate and input_version == expected_dev),
                "archive version mismatch (exact master dev candidate requires explicit opt-in)")
        check_payload(src,commit,input_version)
        check_components(src,commit)
        if formal_run_id is not None:
            require(not (src/COMPONENTS).exists(), "fallback core archive cannot be formal")
            with official_archive(formal_run_id,commit,sha):
                pass  # The local ZIP already matches this independently retrieved ZIP.
        staged=tmp/"staged"; staged.mkdir()
        for item in PAYLOAD:
            if item=="lib":
                (staged/item).mkdir()
                for d in (*WINDOWS,"macOS","linux"):
                    shutil.copytree(src/item/d, staged/item/d)
            elif (src/item).is_dir(): shutil.copytree(src/item,staged/item)
            else: shutil.copy2(src/item,staged/item)
        if (src/COMPONENTS).is_file(): shutil.copy2(src/COMPONENTS,staged/COMPONENTS)
        if input_version != VERSION:
            (staged/"version.txt").write_text(VERSION+"\n")
            original=staged/"source"/f"xege-{input_version}-source.tar.gz"
            canonical=staged/"source"/f"xege-{VERSION}-source.tar.gz"
            require(not canonical.exists(), "ambiguous corresponding source archive")
            original.rename(canonical)
        manifest={"version":VERSION,"source_commit":commit,"archive_sha256":sha,"files":file_hashes(staged)}
        if input_version != VERSION:
            manifest.update(source_archive_version=input_version, candidate_only=True)
        if formal_run_id is not None:
            manifest.update(candidate_only=False,source_tag=CORE_TAG,official_run_id=formal_run_id)
        (staged/MANIFEST).write_text(json.dumps(manifest,sort_keys=True,indent=2)+"\n")
        verify_tree(staged)
        backup=tmp/"backup"; backup.mkdir()
        replaced=[]; saved=[]
        try:
            for name in (*PAYLOAD,MANIFEST,COMPONENTS):
                dst=root/name
                if dst.exists():
                    dst.rename(backup/name); saved.append(name)
                if (staged/name).exists():
                    (staged/name).rename(dst); replaced.append(name)
        except Exception:
            for name in replaced:
                (root/name).rename(staged/name)
            for name in saved:
                (backup/name).rename(root/name)
            raise
    print(f"Imported SDK {VERSION} from core {commit}; inspect git diff and commit only after validation.")


def stage_windows(root,dest):
    verify_tree(root)
    require(not dest.exists(),"Windows staging directory exists; use a fresh path")
    dest.mkdir(parents=True)
    shutil.copytree(root/"include",dest/"include")
    (dest/"lib").mkdir()
    for d in WINDOWS:
        if d!="mingw-w64-debian": shutil.copytree(root/"lib"/d,dest/"lib"/d)
    for f in ("version.txt","source-commit.txt","source-submodules.txt",MANIFEST,"LICENSE","THIRD_PARTY_NOTICES.md"):
        shutil.copy2(root/f,dest/f)
    for d in ("licenses","source"):
        shutil.copytree(root/d,dest/d)
    if (root/COMPONENTS).is_file(): shutil.copy2(root/COMPONENTS,dest/COMPONENTS)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--sdk-root",type=Path,default=ROOT)
    sub=parser.add_subparsers(dest="command",required=True)
    imp=sub.add_parser("import")
    imp.add_argument("--archive",type=Path,required=True,help="local verified merged ZIP from the pinned core commit")
    imp.add_argument("--sha256",required=True)
    imp.add_argument("--source-commit",required=True)
    import_mode=imp.add_mutually_exclusive_group()
    import_mode.add_argument("--allow-dev-candidate", action="store_true",
                             help="accept exact master push dev marker for candidate packaging only")
    import_mode.add_argument("--formal-run-id", type=int,
                             help="verify the exact official tag release workflow and its ZIP")
    verify=sub.add_parser("verify")
    verify_mode=verify.add_mutually_exclusive_group()
    verify_mode.add_argument("--formal", action="store_true",
                             help="require formal provenance and recheck exact official run and payload online")
    verify_mode.add_argument("--candidate", action="store_true",
                             help="require candidate provenance; formal packaging must be explicit")
    stage=sub.add_parser("stage-windows"); stage.add_argument("--output",type=Path,required=True)
    args=parser.parse_args()
    try:
        if args.command=="import": import_zip(args.archive,args.sha256,args.source_commit,args.sdk_root,args.allow_dev_candidate,args.formal_run_id)
        elif args.command=="verify":
            m=verify_tree(args.sdk_root)
            if args.formal: verify_formal_origin(args.sdk_root,m)
            if args.candidate: require(not check_formal_provenance(m,args.sdk_root), "formal SDK requires release.sh --formal")
            print(f"Verified SDK {VERSION} from core {m['source_commit']}")
        else: stage_windows(args.sdk_root,args.output)
    except (ValueError,OSError,KeyError,struct.error,zipfile.BadZipFile,tarfile.TarError,subprocess.CalledProcessError) as exc:
        parser.exit(1,f"SDK validation failed: {exc}\n")


if __name__=="__main__": main()
