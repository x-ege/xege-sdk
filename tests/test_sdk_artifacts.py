import hashlib
import tarfile
import io
import os
import json
from pathlib import Path
import struct
import subprocess
import shutil
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"scripts"))
import sdk_artifacts as sdk

COMMIT="a"*40


def ar(body):
    header=(b"a.o/".ljust(16)+b"0".ljust(12)+b"0".ljust(6)+b"0".ljust(6)+b"100644".ljust(8)+str(len(body)).encode().ljust(10)+b"`\n")
    return b"!<arch>\n"+header+body+(b"\n" if len(body)%2 else b"")


def fake_obj(kind):
    # Header-only synthetic fixtures are intentionally NOT linkable libraries.
    if kind=="elf64": return b"\x7fELF\x02\x01"+bytes(10)+b"\x01\x00\x3e\x00"+bytes(44)
    if kind in ("macho-x64","macho-arm64"):
        return struct.pack("<IIIIIIII",0xFEEDFACF,0x01000007 if kind.endswith("x64") else 0x0100000C,0,1,0,0,0,0)
    return (b"\x64\x86" if kind=="coff64" else b"\x4c\x01")+bytes(18)


def fixture_archive(kind):
    if kind=="universal":
        a,b=(ar(fake_obj(k)) for k in ("macho-x64","macho-arm64"))
        return struct.pack(">II",0xCAFEBABE,2)+struct.pack(">IIIII",0x01000007,0,48,len(a),0)+struct.pack(">IIIII",0x0100000C,0,48+len(a),len(b),0)+a+b
    return ar(fake_obj(kind))


def create_zip(path, invalid=None):
    with zipfile.ZipFile(path,"w") as z:
        h='#define EGE_VERSION "27.01"\n'+"\n".join(f"#define EGE_VERSION_{f} {v}" for f,v in zip(("MAJOR","MINOR","PATCH"),(27,1,0)))
        for f in ("ege.h","ege.zh_CN.h"):
            z.writestr("ege-27.01.0/include/"+f,h)
        z.writestr("ege-27.01.0/demo/sample.cpp","int main(){}")
        z.writestr("ege-27.01.0/version.txt","27.01.0\n")
        z.writestr("ege-27.01.0/source-commit.txt",COMMIT+"\n")
        z.writestr("ege-27.01.0/source-submodules.txt"," "+"b"*40+" 3rdparty/ccap\n")
        license_text=b"GNU LESSER GENERAL PUBLIC LICENSE\nVersion 2.1\nSynthetic test only"
        z.writestr("ege-27.01.0/LICENSE",license_text)
        z.writestr("ege-27.01.0/THIRD_PARTY_NOTICES.md","Synthetic test notice")
        for name in ("ccap-MIT.txt","stb-MIT-or-public-domain.txt","sdefl-sinfl-MIT-or-public-domain.txt","AGPL-3.0.txt"):
            z.writestr("ege-27.01.0/licenses/"+name,"Synthetic test license")
        source=io.BytesIO()
        with tarfile.open(fileobj=source,mode="w:gz") as t:
            for name,data in (("LICENSE",license_text),("source-commit.txt",(COMMIT+"\n").encode()),
                    ("source-submodules.txt",(" "+"b"*40+" 3rdparty/ccap\n").encode()),
                    ("3rdparty/ccap/LICENSE",b"Synthetic test license"),
                    ("src/random.cpp",b"Synthetic"),("CMakeLists.txt",b"Synthetic")):
                entry=tarfile.TarInfo("xege-source/"+name); entry.size=len(data); t.addfile(entry,io.BytesIO(data))
        z.writestr("ege-27.01.0/source/xege-27.01.0-source.tar.gz",source.getvalue())
        for variant in sdk.MINGW:
            profile={"compiler_version":sdk.FIXED_COMPILERS.get(variant,"13-win32" if variant=="mingw-w64-debian" else "15.2.0"),"target":"x86_64-w64-mingw32",
                "thread_model":"posix","crt":"msvcrt","exception_model":"seh","mingw_w64_version":"12","compiler_verbose":"Synthetic test profile","source_archive_sha256":"c"*64}
            z.writestr(f"ege-27.01.0/lib/{variant}/toolchain.json",json.dumps(profile))
            z.writestr(f"ege-27.01.0/lib/{variant}/compiler-version.txt",profile["compiler_version"]+"\n")
            for file,key in (("compiler-target","target"),("thread-model","thread_model"),("crt","crt"),("exception-model","exception_model")):
                z.writestr(f"ege-27.01.0/lib/{variant}/{file}.txt",str(profile[key])+"\n")
        for p,kind in sdk.REQUIRED.items():
            z.writestr("ege-27.01.0/"+p,fixture_archive("coff64" if p==invalid else kind))
        z.writestr("ege-27.01.0/lib/vs2010/old.lib",b"legacy")


class SDKTest(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.base=Path(self.temp.name); self.root=self.base/"sdk"; self.root.mkdir()
        subprocess.run(["git","init","-q",str(self.root)],check=True)
        (self.root/"version.txt").write_text("25.11.0\n")
        subprocess.run(["git","-C",str(self.root),"add","version.txt"],check=True)
        subprocess.run(["git","-C",str(self.root),"-c","user.name=SDK Test","-c","user.email=sdk-test@example.invalid","commit","-qm","initial"],check=True)
        self.archive=self.base/"core.zip"; create_zip(self.archive)
    def test_import_and_tamper(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        m=sdk.verify_tree(self.root)
        self.assertEqual(m["source_commit"],COMMIT)
        self.assertFalse((self.root/"lib/vs2010").exists())
        dest=self.base/"windows"; sdk.stage_windows(self.root,dest)
        self.assertEqual({p.name for p in (dest/"lib").iterdir()},{"msvc","mingw64","redpanda","codeblocks","clion"})
        (self.root/"demo/sample.cpp").write_text("modified")
        with self.assertRaisesRegex(ValueError,"manifest"):
            sdk.verify_tree(self.root)
    def test_calendar_patch_keeps_human_display(self):
        header='#define EGE_VERSION "27.01.2"\n#define EGE_VERSION_MAJOR 27\n#define EGE_VERSION_MINOR 1\n#define EGE_VERSION_PATCH 2\n'
        sdk.check_header_version(header,"fixture","27.01.2")
        with self.assertRaisesRegex(ValueError,"public header version mismatch"):
            sdk.check_header_version(header.replace('"27.01.2"','"27.01"'),"fixture","27.01.2")

    def test_calendar_header_versions_rejected_without_import(self):
        cases=(("EGE_VERSION_MINOR 1","EGE_VERSION_MINOR 01","noncanonical decimal"),
               ("EGE_VERSION_MINOR 1","EGE_VERSION_MINOR 2","header version mismatch"),
               ('EGE_VERSION "27.01"','EGE_VERSION "27.1"',"public header version mismatch"))
        for i,(old,new,message) in enumerate(cases):
            bad=self.base/f"bad-header-{i}.zip"
            with zipfile.ZipFile(self.archive) as original, zipfile.ZipFile(bad,"w") as out:
                for member in original.infolist():
                    data=original.read(member)
                    if member.filename.endswith("/include/ege.zh_CN.h"):
                        data=data.replace(old.encode(),new.encode())
                    out.writestr(member.filename,data)
            with self.assertRaisesRegex(ValueError,message):
                sdk.import_zip(bad,sdk.digest(bad),COMMIT,self.root)
            self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_wrong_sha_no_write(self):
        with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
            sdk.import_zip(self.archive,"b"*64,COMMIT,self.root)
        self.assertEqual((self.root/"version.txt").read_text(),"25.11.0\n")
    def dev_zip(self, marker):
        archive=self.base/"dev.zip"
        with zipfile.ZipFile(self.archive) as original, zipfile.ZipFile(archive,"w") as z:
            for item in original.infolist():
                name=item.filename.replace("ege-27.01.0", "ege-"+marker)
                data=original.read(item)
                if name.endswith("/version.txt"):
                    data=(marker+"\n").encode()
                z.writestr(name,data)
        return archive

    def test_exact_master_dev_archive_normalizes_metadata_only(self):
        marker="27.01-dev-"+COMMIT[:7]
        archive=self.dev_zip(marker)
        sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root,allow_dev_candidate=True)
        m=sdk.verify_tree(self.root)
        self.assertEqual(m["source_archive_version"],marker)
        self.assertIs(m["candidate_only"],True)
        self.assertEqual(m["archive_sha256"],sdk.digest(archive))
        self.assertEqual((self.root/"version.txt").read_text(),"27.01.0\n")
        with zipfile.ZipFile(archive) as z:
            self.assertEqual((self.root/"source/xege-27.01.0-source.tar.gz").read_bytes(),
                             z.read(f"ege-{marker}/source/xege-{marker}-source.tar.gz"))
            for path in sdk.REQUIRED:
                self.assertEqual((self.root/path).read_bytes(),z.read(f"ege-{marker}/{path}"))

    def test_unrelated_master_dev_marker_rejected(self):
        archive=self.dev_zip("27.01-dev-bbbbbbb")
        with self.assertRaisesRegex(ValueError,"archive version mismatch"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root,allow_dev_candidate=True)
        self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_master_dev_requires_opt_in(self):
        archive=self.dev_zip("27.01-dev-"+COMMIT[:7])
        with self.assertRaisesRegex(ValueError,"explicit opt-in"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root)
        self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_arbitrary_dev_marker_rejected(self):
        archive=self.dev_zip("27.01-rc1")
        with self.assertRaisesRegex(ValueError,"archive version mismatch"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root,allow_dev_candidate=True)
        self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_dev_candidate_wrong_hash_rejected(self):
        archive=self.dev_zip("27.01-dev-"+COMMIT[:7])
        with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
            sdk.import_zip(archive,"b"*64,COMMIT,self.root,allow_dev_candidate=True)
        self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_dev_full_source_commit_mismatch_rejected(self):
        archive=self.dev_zip("27.01-dev-"+COMMIT[:7])
        with self.assertRaisesRegex(ValueError,"source commit"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT[:7]+"b"*33,self.root,allow_dev_candidate=True)
        self.assertFalse((self.root/sdk.MANIFEST).exists())

    def test_wrong_source_no_write(self):
        with self.assertRaisesRegex(ValueError,"source commit"):
            sdk.import_zip(self.archive,sdk.digest(self.archive),"b"*40,self.root)
        self.assertFalse((self.root/sdk.MANIFEST).exists())
    def test_wrong_native_format_no_write(self):
        archive=self.base/"bad.zip"; create_zip(archive,"lib/linux/x86_64/libgraphics.a")
        with self.assertRaisesRegex(ValueError,"non-elf64"):
            sdk.import_zip(archive,sdk.digest(archive),COMMIT,self.root)
        self.assertFalse((self.root/sdk.MANIFEST).exists())
    def test_dirty_payload_no_write(self):
        (self.root/"version.txt").write_text("local change")
        with self.assertRaisesRegex(ValueError,"local edits"):
            sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        self.assertEqual((self.root/"version.txt").read_text(),"local change")
    def test_traversal_no_write(self):
        bad=self.base/"traversal.zip"
        with zipfile.ZipFile(bad,"w") as z: z.writestr("../escaped",b"x")
        with self.assertRaisesRegex(ValueError,"unsafe archive path"):
            sdk.import_zip(bad,sdk.digest(bad),COMMIT,self.root)
        self.assertFalse((self.base/"escaped").exists())
    def test_submodule_mismatch_rejected(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        (self.root/"source-submodules.txt").write_text("+"+"b"*40+" 3rdparty/ccap\n")
        with self.assertRaisesRegex(ValueError,"invalid source-submodules"):
            sdk.verify_tree(self.root)
    def test_fallback_component_manifest(self):
        with zipfile.ZipFile(self.archive,"a") as z:
            components={"version":sdk.VERSION,"source_commit":COMMIT,"candidate_only":True,
                        "components":[{"path":path,"source_commit":COMMIT,
                                       "file_sha256":hashlib.sha256(fixture_archive(kind)).hexdigest()}
                                      for path,kind in sdk.REQUIRED.items()]}
            z.writestr("ege-27.01.0/"+sdk.COMPONENTS,json.dumps(components))
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        self.assertIn(sdk.COMPONENTS,sdk.verify_tree(self.root)["files"])
        manifest=self.root/sdk.COMPONENTS
        components=json.loads(manifest.read_text())
        components["components"][0]["file_sha256"]="b"*64
        manifest.write_text(json.dumps(components))
        with self.assertRaisesRegex(ValueError,"fallback component SHA mismatch"):
            sdk.verify_tree(self.root)
    def test_archive_build_info_consistency(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        info={"candidate_only":True,"version":sdk.VERSION,"source_commit":COMMIT,
              "source_archive_sha256":sdk.digest(self.archive),"sdk_commit":"d"*40,
              "installer_commit":"e"*40}
        target=self.root/"sdk-build-info.json"
        target.write_text(json.dumps(info))
        sdk.verify_tree(self.root)
        info["source_commit"]="c"*40
        target.write_text(json.dumps(info))
        with self.assertRaisesRegex(ValueError,"archive build provenance"):
            sdk.verify_tree(self.root)
    @unittest.skipUnless(shutil.which("cmake"), "CMake unavailable")
    def test_msvc_consumer_toolset_guard(self):
        # Exercise the actual SDK import module in a configure-only synthetic
        # project. Simulated toolset identifiers test the guard, not ABI.
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        shutil.copytree(Path(__file__).resolve().parents[1]/"cmake",self.root/"cmake")
        src=self.base/"guard"; src.mkdir()
        module=(self.root/"cmake/EgeSDK.cmake").as_posix()
        (src/"CMakeLists.txt").write_text(
            "cmake_minimum_required(VERSION 3.13)\n"
            "project(toolset_guard LANGUAGES NONE)\n"
            "set(WIN32 TRUE)\nset(MSVC TRUE)\nset(CMAKE_SIZEOF_VOID_P 8)\n"
            "set(MSVC_VERSION \"${TEST_MSVC}\")\n"
            "set(CMAKE_VS_PLATFORM_TOOLSET_VERSION \"${TEST_TOOLSET}\")\n"
            "set(CMAKE_CXX_COMPILER_LINKER_ID MSVC)\n"
            "set(CMAKE_CXX_COMPILER_LINKER_VERSION \"${TEST_LINKER}\")\n"
            f'include("{module}")\n')
        cases=[("1916","14.16","14.16",False),("1928","14.28","14.28",False),
               ("1929","14.29","14.29.30133",True),("1929","14.29.30132","14.29.30132",False),("1929","14.29.30133","14.29.30133",True),("1938","14.38","14.28",False),
               ("1938","14.28","14.38",False),("1944","14.44","14.44.35207",True)]
        for i,(compiler,toolset,linker,accepted) in enumerate(cases):
            result=subprocess.run(["cmake","-S",str(src),"-B",str(self.base/f"guard-{i}"),
                "-G","Ninja" if sys.platform=="win32" else "Unix Makefiles",
                f"-DTEST_MSVC={compiler}",f"-DTEST_TOOLSET={toolset}",f"-DTEST_LINKER={linker}"],
                text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            self.assertEqual(result.returncode==0,accepted,result.stdout)
            if not accepted: self.assertIn("14.29",result.stdout)
    @unittest.skipUnless(shutil.which("cmake") and sys.platform!="win32", "fixture shell unavailable")
    def test_mingw_consumer_profile_guard(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        shutil.copytree(Path(__file__).resolve().parents[1]/"cmake",self.root/"cmake")
        compiler=self.base/"fake-g++"
        compiler.write_text("""#!/bin/sh
case "$1" in
  -dumpfullversion) printf '13.1.0\\n';;
  -dumpmachine) printf 'x86_64-w64-mingw32\\n';;
  -v) printf 'Thread model: posix\\n' >&2;;
  -dM) printf '#define __SEH__ 1\\n';;
  *) exit 1;;
esac
""")
        compiler.chmod(0o755)
        src=self.base/"mingw-guard";src.mkdir()
        module=(self.root/"cmake/EgeSDK.cmake").as_posix()
        (src/"CMakeLists.txt").write_text("cmake_minimum_required(VERSION 3.13)\n"
          "project(profile LANGUAGES NONE)\nset(WIN32 TRUE)\nset(MINGW TRUE)\nset(MSVC FALSE)\n"
          "set(CMAKE_SIZEOF_VOID_P 8)\n"
          f'set(CMAKE_CXX_COMPILER "{compiler.as_posix()}")\ninclude("{module}")\n')
        for variant,accepted in (("clion",True),("redpanda",False),("codeblocks",False)):
            result=subprocess.run(["cmake","-S",str(src),"-B",str(self.base/f"mingw-{variant}"),
                "-G","Unix Makefiles",f"-DEGE_MINGW_VARIANT={variant}"],text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            self.assertEqual(result.returncode==0,accepted,result.stdout)
            if not accepted: self.assertIn("XEGE MinGW profile mismatch",result.stdout)
    def test_wrong_fixed_toolchain_metadata(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        d=self.root/"lib/clion"
        profile=json.loads((d/"toolchain.json").read_text())
        profile["compiler_version"]="15.2.0"
        (d/"toolchain.json").write_text(json.dumps(profile))
        (d/"compiler-version.txt").write_text("15.2.0")
        with self.assertRaisesRegex(ValueError,"wrong compiler for clion"):
            sdk.verify_tree(self.root)
    def test_missing_legal_payload(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        (self.root/"LICENSE").unlink()
        with self.assertRaisesRegex(ValueError,"missing package path: LICENSE"):
            sdk.verify_tree(self.root)
    def test_corresponding_source_mismatch(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        source=self.root/"source"/f"xege-{sdk.VERSION}-source.tar.gz"
        buf=io.BytesIO()
        with tarfile.open(fileobj=buf,mode="w:gz") as t:
            for name,data in (("LICENSE",(self.root/"LICENSE").read_bytes()),("source-commit.txt",b"f"*40)):
                e=tarfile.TarInfo("source/"+name);e.size=len(data);t.addfile(e,io.BytesIO(data))
        source.write_bytes(buf.getvalue())
        with self.assertRaisesRegex(ValueError,"corresponding source commit mismatch"):
            sdk.verify_tree(self.root)
    @unittest.skipIf(sys.platform=="win32", "shell entry point fixture uses POSIX executable")
    def test_formal_shell_entrypoints(self):
        # A test-only gh executable returns a recorded-shaped synthetic API run
        # and copies the synthetic archive. Never touches GitHub or a real tag.
        repo=Path(__file__).resolve().parents[1]
        for file in ("release.sh","update-libs.sh","build-installer.sh",".gitignore"):
            shutil.copy2(repo/file,self.root/file)
        for file in ("scripts/sdk_artifacts.py", ".github/workflows/release.yml"):
            dest=self.root/file; dest.parent.mkdir(parents=True,exist_ok=True); shutil.copy2(repo/file,dest)
        for file in ("CMakeLists.txt","README.md","CHANGELOG.md","egelogo.jpg","说明.txt"):
            (self.root/file).write_text("synthetic package fixture\n")
        for dirname in ("cmake","man","doc",".vscode","tests/consumer"):
            dest=self.root/dirname; dest.mkdir(parents=True); (dest/"test.txt").write_text("fixture")
        def commit():
            subprocess.run(["git","-C",str(self.root),"add","-A"],check=True)
            subprocess.run(["git","-C",str(self.root),"-c","commit.gpgsign=false","-c","user.name=SDK Test","-c","user.email=test@example.invalid","commit","-qm","test fixture"],check=True)
        commit()
        bindir=self.base/"bin"; bindir.mkdir(); ghost=bindir/"gh"
        ghost.write_text('''#!/usr/bin/env python3
import json, os, shutil, sys
from pathlib import Path
settings=json.loads(Path(os.environ["SDK_TEST_GH_JSON"]).read_text())
args=sys.argv[1:]
if args[:3]==["api","--hostname","github.com"]:
    print(json.dumps(settings[args[3]]))
elif args[:7]==["run","download","123","--repo","github.com/x-ege/xege","--name","ege-release-27.01.0"] and args[7]=="--dir":
    shutil.copyfile(settings["archive"],Path(args[8])/"ege-27.01.0.zip")
else:
    raise SystemExit("Unexpected fake gh invocation: "+str(args))
'''); ghost.chmod(0o755)
        config=self.base/"fake-run.json"
        prefix="repos/x-ege/xege"
        run_endpoint=prefix+"/actions/runs/123"
        ref_endpoint=prefix+"/git/ref/tags/v27.01.0"
        jobs_endpoint=run_endpoint+"/jobs?filter=latest&per_page=100"
        valid={ref_endpoint:{"ref":"refs/tags/v27.01.0","object":{"type":"tag","sha":"d"*40}},
               prefix+"/git/tags/"+"d"*40:{"object":{"type":"commit","sha":COMMIT}},
               run_endpoint:{"id":123,"head_sha":COMMIT,"head_branch":"v27.01.0","event":"push","status":"completed","conclusion":"success","head_repository":{"full_name":"x-ege/xege"},"path":".github/workflows/release.yml"},
               jobs_endpoint:{"total_count":1,"jobs":[{"name":"Publish Draft Release (validated tag only)","conclusion":"success"}]},"archive":str(self.archive)}
        env=dict(os.environ,PATH=str(bindir)+os.pathsep+os.environ["PATH"],SDK_TEST_GH_JSON=str(config))
        def shell(command,*args,success=True,error=None,env=env):
            result=subprocess.run(["bash",str(self.root/command),*args],env=env,text=True,stdout=subprocess.PIPE,stderr=subprocess.STDOUT)
            self.assertEqual(result.returncode==0,success,result.stdout)
            if error: self.assertIn(error,result.stdout)
            return result
        def write(): config.write_text(json.dumps(valid))
        write()
        arguments=("--archive",str(self.archive),"--sha256",sdk.digest(self.archive),"--source-commit",COMMIT)
        formal=(*arguments,"--formal-run-id","123")
        # Candidate exact-version archive is still a candidate, never formal.
        shell("update-libs.sh",*arguments); commit()
        shell("release.sh","--formal",success=False,error="formal packaging requires an official core tag import")
        shell("release.sh")
        zpath=self.root/"ege-27.01.0.zip"
        with zipfile.ZipFile(zpath) as z:
            self.assertIs(json.loads(z.read("ege-27.01.0/sdk-build-info.json"))["candidate_only"],True)
        for output in self.root.glob("ege-27.01.0*"):
            if output.is_dir(): shutil.rmtree(output)
            else: output.unlink()
        original=(self.root/sdk.MANIFEST).read_bytes()
        # Ref, run, and actual draft gate all independently reject.
        for obj,key,value,error in (
            (valid[prefix+"/git/tags/"+"d"*40]["object"],"sha","e"*40,"official tag does not resolve"),
            (valid[run_endpoint],"head_branch","master","not a successful official core tag"),
            (valid[run_endpoint],"conclusion","failure","not a successful official core tag"),
            (valid[jobs_endpoint]["jobs"][0],"conclusion","skipped","official draft publication job did not succeed"),
        ):
            old=obj[key]; obj[key]=value; write()
            shell("update-libs.sh",*formal,success=False,error=error)
            self.assertEqual((self.root/sdk.MANIFEST).read_bytes(),original)
            obj[key]=old
        other=self.base/"other.zip"; other.write_bytes(b"wrong")
        valid["archive"]=str(other); write()
        shell("update-libs.sh",*formal,success=False,error="official workflow ZIP SHA-256 mismatch")
        valid["archive"]=str(self.archive); write()
        dev=self.dev_zip("27.01-dev-"+COMMIT[:7])
        shell("update-libs.sh","--archive",str(dev),"--sha256",sdk.digest(dev),"--source-commit",COMMIT,"--formal-run-id","123",success=False,error="archive version mismatch")
        self.assertEqual((self.root/sdk.MANIFEST).read_bytes(),original)
        shell("update-libs.sh",*formal)
        m=sdk.verify_tree(self.root); self.assertIs(m["candidate_only"],False); self.assertEqual(m["official_run_id"],123)
        # A changed payload plus rewritten file hashes cannot pass formal online verification.
        modified=self.root/"demo/sample.cpp"; initial=modified.read_bytes(); modified.write_text("fake")
        m["files"]=sdk.file_hashes(self.root); (self.root/sdk.MANIFEST).write_text(json.dumps(m)); commit()
        shell("release.sh","--formal",success=False,error="formal SDK payload does not match official core ZIP")
        modified.write_bytes(initial); m["files"]=sdk.file_hashes(self.root); (self.root/sdk.MANIFEST).write_text(json.dumps(m)); commit()
        shell("release.sh",success=False,error="formal SDK requires release.sh --formal")
        shell("release.sh","--formal")
        dest=self.base/"expanded"; dest.mkdir(); packaged=sdk.safe_zip_extract(zpath,dest)
        sdk.verify_tree(packaged)  # offline verification requires no gh
        info=json.loads((packaged/"sdk-build-info.json").read_text()); self.assertIs(info["candidate_only"],False)
        self.assertEqual(info["source_tag"],"v27.01.0"); self.assertEqual(info["official_run_id"],123)
        self.assertEqual(info["source_archive_sha256"],sdk.digest(self.archive))

    def test_forged_formal_metadata_rejected(self):
        sdk.import_zip(self.archive,sdk.digest(self.archive),COMMIT,self.root)
        m=sdk.verify_tree(self.root); m["candidate_only"]=False
        (self.root/sdk.MANIFEST).write_text(json.dumps(m))
        with self.assertRaisesRegex(ValueError,"invalid formal provenance"):
            sdk.verify_tree(self.root)

    def test_wrong_mac_archive(self):
        with self.assertRaisesRegex(ValueError,"not universal"):
            sdk.verify_archive(ar(fake_obj("coff64")),"universal")


if __name__=="__main__": unittest.main()
