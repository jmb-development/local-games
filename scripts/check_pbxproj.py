#!/usr/bin/env python3
"""Static checker for App/LocalGames.xcodeproj. Runs anywhere (Linux included); needs no Xcode and no packages.

    python3 -I scripts/check_pbxproj.py                  # check App/LocalGames.xcodeproj
    python3 -I scripts/check_pbxproj.py path/to/X.xcodeproj
    python3 -I scripts/check_pbxproj.py --self-test      # prove the checks catch corrupted projects
    python3 -I scripts/check_pbxproj.py -v               # also list every passing check

project.pbxproj is parsed with the small OpenStep-plist parser below. Checks:
  * every 24-hex object ID referenced anywhere exists in `objects`; rootObject is a PBXProject;
    every object is reachable from rootObject; IDs are unique (duplicate keys are a parse error);
  * the `/* comment */` after each ID matches what Xcode would write for that object;
  * targets: buildPhases, buildConfigurationList, dependencies, productReference and
    packageProductDependencies resolve to objects of the right `isa`;
  * the LocalGamesKit product dependency is in the app target's packageProductDependencies and is linked by a
    PBXBuildFile in the Frameworks phase; the XCLocalSwiftPackageReference is in the project's packageReferences
    and points at a directory with a Package.swift that declares that library product;
  * every file reference / group path exists on disk relative to the project;
  * no file or package product is built twice by one target;
  * required build settings; Info.plist, entitlements, privacy manifest, asset catalog (or an Icon Composer
    AppIcon.icon), shared scheme, workspace, the app's Swift entry point and App/project.yml agree with the project.
  * the settings the README tells you to change in Xcode (team, bundle id, version, build number) are only
    format-checked, so the checker stays green after you follow the README.
Exit status 0 when everything passes, 1 otherwise.
"""
import json
import os
import plistlib
import re
import sys
import xml.etree.ElementTree as ET

# --------------------------------------------------------------------------------------------------------------
# OpenStep plist parser (the format of project.pbxproj)
# --------------------------------------------------------------------------------------------------------------


class ParseError(Exception):
    pass


_UNQUOTED = re.compile(r"[A-Za-z0-9_$+/:.\-]+")
_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\", "'": "'"}


def tokenize(text):
    """Yields (kind, value, line). kind: one of '{}()=;,', 'string', 'comment'."""
    i, n, line = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif c in " \t\r":
            i += 1
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            if j < 0:
                raise ParseError(f"line {line}: unterminated /* comment")
            body = text[i + 2:j]
            yield ("comment", body.strip(), line)
            line += body.count("\n")
            i = j + 2
        elif text.startswith("//", i):
            j = text.find("\n", i)
            i = n if j < 0 else j
        elif c in "{}()=;,":
            yield (c, c, line)
            i += 1
        elif c == '"':
            j, buf, start = i + 1, [], line
            while True:
                if j >= n:
                    raise ParseError(f"line {start}: unterminated string")
                ch = text[j]
                if ch == "\\":
                    nxt = text[j + 1] if j + 1 < n else ""
                    if nxt not in _ESCAPES:
                        raise ParseError(f"line {line}: unsupported escape \\{nxt}")
                    buf.append(_ESCAPES[nxt])
                    j += 2
                    continue
                if ch == '"':
                    break
                if ch == "\n":
                    line += 1
                buf.append(ch)
                j += 1
            yield ("string", "".join(buf), start)
            i = j + 1
        else:
            m = _UNQUOTED.match(text, i)
            if not m:
                raise ParseError(f"line {line}: unexpected character {c!r}")
            yield ("string", m.group(0), line)
            i = m.end()


class Parser:
    """Recursive-descent parser. Records `annotations`: (string, comment, line) for every string token that is
    immediately followed by a /* comment */ (that is how Xcode labels object IDs)."""

    def __init__(self, text):
        if not text.startswith("// !$*UTF8*$!"):
            raise ParseError("line 1: missing '// !$*UTF8*$!' header")
        self.toks = list(tokenize(text))
        self.pos = 0
        self.annotations = []

    def _peek(self):
        return self.toks[self.pos] if self.pos < len(self.toks) else ("eof", None, -1)

    def _skip_comments(self):
        while self._peek()[0] == "comment":
            self.pos += 1

    def _expect(self, kind):
        self._skip_comments()
        tok = self._peek()
        if tok[0] != kind:
            raise ParseError(f"line {tok[2]}: expected {kind!r}, found {tok[1]!r}")
        self.pos += 1
        return tok

    def _string(self):
        tok = self._expect("string")
        nxt = self._peek()
        if nxt[0] == "comment":
            self.annotations.append((tok[1], nxt[1], tok[2]))
            self.pos += 1
        return tok[1]

    def value(self):
        self._skip_comments()
        kind = self._peek()[0]
        if kind == "{":
            return self._dict()
        if kind == "(":
            return self._array()
        if kind == "string":
            return self._string()
        tok = self._peek()
        raise ParseError(f"line {tok[2]}: expected a value, found {tok[1]!r}")

    def _dict(self):
        self._expect("{")
        result = {}
        while True:
            self._skip_comments()
            if self._peek()[0] == "}":
                self.pos += 1
                return result
            line = self._peek()[2]
            key = self._string()
            self._expect("=")
            val = self.value()
            self._expect(";")
            if key in result:
                raise ParseError(f"line {line}: duplicate key {key!r}")
            result[key] = val

    def _array(self):
        self._expect("(")
        items = []
        while True:
            self._skip_comments()
            if self._peek()[0] == ")":
                self.pos += 1
                return items
            items.append(self.value())
            self._skip_comments()
            kind = self._peek()[0]
            if kind == ",":
                self.pos += 1
            elif kind != ")":
                tok = self._peek()
                raise ParseError(f"line {tok[2]}: expected ',' or ')', found {tok[1]!r}")

    def parse(self):
        root = self.value()
        self._skip_comments()
        if self._peek()[0] != "eof":
            raise ParseError(f"line {self._peek()[2]}: unexpected data after the root dictionary")
        return root


# --------------------------------------------------------------------------------------------------------------
# Expectations for this repository
# --------------------------------------------------------------------------------------------------------------

APP_TARGET = "LocalGames"
PACKAGE_PRODUCT = "LocalGamesKit"
PACKAGE_RELATIVE_PATH = "../Packages/LocalGamesKit"

# Exact values of the *effective* setting (target overrides project) in every configuration of the app target.
APP_SETTINGS = {
    "IPHONEOS_DEPLOYMENT_TARGET": "26.0",
    "SDKROOT": "iphoneos",
    "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
    "TARGETED_DEVICE_FAMILY": "1,2",  # iPhone and iPad
    "SWIFT_VERSION": "6.0",
    "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor",
    "PRODUCT_NAME": "$(TARGET_NAME)",
    "INFOPLIST_FILE": "LocalGames/Info.plist",
    "GENERATE_INFOPLIST_FILE": "NO",
    "CODE_SIGN_STYLE": "Automatic",
    "CODE_SIGN_ENTITLEMENTS": "LocalGames/LocalGames.entitlements",
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
    "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "ENABLE_PREVIEWS": "YES",
    "SWIFT_EMIT_LOC_STRINGS": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES",
    "ENABLE_STRICT_OBJC_MSGSEND": "YES",
    "CLANG_ENABLE_MODULES": "YES",
    "CLANG_ENABLE_OBJC_ARC": "YES",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
}
PER_CONFIG_SETTINGS = {
    "Debug": {"SWIFT_OPTIMIZATION_LEVEL": "-Onone", "DEBUG_INFORMATION_FORMAT": "dwarf",
              "MTL_ENABLE_DEBUG_INFO": "INCLUDE_SOURCE", "ONLY_ACTIVE_ARCH": "YES", "ENABLE_TESTABILITY": "YES",
              "GCC_OPTIMIZATION_LEVEL": "0"},
    "Release": {"SWIFT_OPTIMIZATION_LEVEL": "-O", "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym",
                "MTL_ENABLE_DEBUG_INFO": "NO", "SWIFT_COMPILATION_MODE": "wholemodule", "VALIDATE_PRODUCT": "YES",
                "ENABLE_NS_ASSERTIONS": "NO"},
}
# Settings the user is expected to edit in Xcode (team, bundle id, versions): only their format is checked.
FORMAT_SETTINGS = {
    "PRODUCT_BUNDLE_IDENTIFIER": r"[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+",
    "DEVELOPMENT_TEAM": r"([A-Z0-9]{10})?",
    "MARKETING_VERSION": r"\d+(\.\d+){0,2}",
    "CURRENT_PROJECT_VERSION": r"\d+(\.\d+){0,2}",
}
# Swift 6 settings must sit on the app target so they never apply to anything else.
TARGET_LEVEL_ONLY = ["SWIFT_VERSION", "SWIFT_APPROACHABLE_CONCURRENCY", "SWIFT_DEFAULT_ACTOR_ISOLATION"]

PRIVACY_MANIFEST = "PrivacyInfo.xcprivacy"
# Required-reason API categories and the reason codes Apple documents for each (TN: "Describing use of required
# reason API"). A typo in a code means App Store Connect treats the API as undeclared.
PRIVACY_REASONS = {
    "NSPrivacyAccessedAPICategoryUserDefaults": {"CA92.1", "1C8F.1", "C56D.1", "AC6B.1"},
    "NSPrivacyAccessedAPICategorySystemBootTime": {"35F9.1", "8FFB.1", "3D61.1"},
    "NSPrivacyAccessedAPICategoryFileTimestamp": {"DDA9.1", "C617.1", "3B52.1", "0A2A.1"},
    "NSPrivacyAccessedAPICategoryDiskSpace": {"85F4.1", "E174.1", "7D9E.1", "B728.1"},
    "NSPrivacyAccessedAPICategoryActiveKeyboards": {"3EC4.1", "54BD.1"},
}
LOCAL_NETWORK_TEXT = "KTG connects to nearby iPhones and iPads so you can play together without internet."
XCODE_PROVIDED_VARS = {"EXECUTABLE_NAME", "PRODUCT_BUNDLE_PACKAGE_TYPE", "DEVELOPMENT_LANGUAGE", "PRODUCT_NAME",
                       "PRODUCT_MODULE_NAME", "TARGET_NAME"}

ID_RE = re.compile(r"^[0-9A-F]{24}$")
PHASE_NAMES = {
    "PBXSourcesBuildPhase": "Sources", "PBXFrameworksBuildPhase": "Frameworks",
    "PBXResourcesBuildPhase": "Resources", "PBXHeadersBuildPhase": "Headers",
    "PBXCopyFilesBuildPhase": "CopyFiles", "PBXShellScriptBuildPhase": "ShellScript",
}
FILE_LIKE = {"PBXFileReference", "PBXVariantGroup", "XCVersionGroup", "PBXReferenceProxy"}
GROUP_LIKE = {"PBXGroup", "PBXVariantGroup", "XCVersionGroup"}
TARGET_ISAS = {"PBXNativeTarget", "PBXAggregateTarget", "PBXLegacyTarget"}
PACKAGE_REF_ISAS = {"XCLocalSwiftPackageReference", "XCRemoteSwiftPackageReference"}
NO_COMMENT = object()   # sentinel: Xcode writes no comment for this object (e.g. the main group)


# --------------------------------------------------------------------------------------------------------------
# Checker
# --------------------------------------------------------------------------------------------------------------


def _strings(value):
    """Every string inside a parsed value, dictionary keys included."""
    if isinstance(value, str):
        yield value
    elif isinstance(value, list):
        for item in value:
            yield from _strings(item)
    elif isinstance(value, dict):
        for key, item in value.items():
            yield key
            yield from _strings(item)


class Checker:
    def __init__(self, xcodeproj, pbxproj_text=None):
        self.xcodeproj = os.path.abspath(xcodeproj)
        self.project_dir = os.path.dirname(self.xcodeproj)
        self.project_name = os.path.basename(self.xcodeproj)[: -len(".xcodeproj")]
        self.app_dir = self.project_dir
        if pbxproj_text is None:
            with open(os.path.join(self.xcodeproj, "project.pbxproj"), encoding="utf-8") as f:
                pbxproj_text = f.read()
        self.text = pbxproj_text
        self.results = []   # (ok, message)

    # -- helpers -------------------------------------------------------------------------------------------
    def check(self, ok, message):
        self.results.append((bool(ok), message))
        return bool(ok)

    @property
    def failures(self):
        return [m for ok, m in self.results if not ok]

    def isa(self, oid):
        return self.objects.get(oid, {}).get("isa")

    def ref(self, oid, isas, context):
        """Resolve an ID that must point at an object whose isa is in `isas`."""
        if not self.check(isinstance(oid, str) and oid in self.objects, f"{context}: {oid!r} exists in objects"):
            return None
        if not self.check(self.isa(oid) in isas, f"{context}: {oid} is a {self.isa(oid)} (must be one of {sorted(isas)})"):
            return None
        return self.objects[oid]

    def display_name(self, oid):
        o = self.objects.get(oid, {})
        if o.get("isa") == "XCSwiftPackageProductDependency":
            return o.get("productName")
        if "name" in o:
            return o["name"]
        if "path" in o:
            return os.path.basename(o["path"].rstrip("/"))
        return None

    # -- driver --------------------------------------------------------------------------------------------
    def run(self):
        try:
            parser = Parser(self.text)
            self.root = parser.parse()
            self.annotations = parser.annotations
        except (ParseError, IndexError, RecursionError) as e:
            self.check(False, f"project.pbxproj does not parse: {e}")
            return self
        self.check(True, "project.pbxproj parses as an OpenStep plist with unique keys")
        if not self.check_top_level():
            return self
        steps = [self.check_ids, self.check_project, self.check_config_lists, self.check_targets,
                 self.check_build_phases, self.check_package, self.check_groups_and_paths,
                 self.check_package_folder_reference, self.check_reachability, self.check_comments, self.check_settings, self.check_info_plist,
                 self.check_entitlements, self.check_privacy_manifest, self.check_assets, self.check_scheme, self.check_workspace,
                 self.check_app_source, self.check_project_yml]
        for step in steps:
            try:
                step()
            except Exception as e:   # a crash in one step must not hide the others
                self.check(False, f"{step.__name__} crashed: {type(e).__name__}: {e}")
        return self

    # -- structure -----------------------------------------------------------------------------------------
    def check_top_level(self):
        r = self.root
        ok = self.check(isinstance(r, dict), "root is a dictionary")
        ok = ok and self.check(r.get("archiveVersion") == "1", "archiveVersion is 1")
        ok = ok and self.check(isinstance(r.get("classes"), dict), "classes is a dictionary")
        ov = r.get("objectVersion", "") if ok else ""
        ok = ok and self.check(isinstance(ov, str) and ov.isdigit() and int(ov) >= 56, f"objectVersion {ov!r} is 56 or newer")
        ok = ok and self.check(isinstance(r.get("objects"), dict) and r["objects"], "objects is a non-empty dictionary")
        if ok:
            self.objects = r["objects"]
        return ok

    def check_ids(self):
        bad = [k for k in self.objects if not ID_RE.match(k)]
        self.check(not bad, f"object IDs are 24 uppercase hex characters (bad: {bad})")
        no_isa = [k for k, v in self.objects.items() if not (isinstance(v, dict) and isinstance(v.get("isa"), str))]
        self.check(not no_isa, f"every object is a dictionary with an isa (bad: {no_isa})")
        referenced = set(s for v in self.objects.values() for s in _strings(v) if ID_RE.match(s))
        referenced.add(self.root.get("rootObject", ""))
        missing = sorted(s for s in referenced if s not in self.objects)
        self.check(not missing, f"every referenced object ID exists in objects (missing: {missing})")

    def check_project(self):
        root_id = self.root.get("rootObject")
        self.project = self.ref(root_id, {"PBXProject"}, "rootObject")
        if self.project is None:
            raise RuntimeError("no PBXProject root; later checks skipped")
        p = self.project
        self.ref(p.get("buildConfigurationList"), {"XCConfigurationList"}, "PBXProject.buildConfigurationList")
        self.ref(p.get("mainGroup"), {"PBXGroup"}, "PBXProject.mainGroup")
        self.ref(p.get("productRefGroup"), {"PBXGroup"}, "PBXProject.productRefGroup")
        targets = p.get("targets", [])
        self.check(isinstance(targets, list) and targets, "PBXProject.targets is a non-empty list")
        for t in targets:
            self.ref(t, TARGET_ISAS, "PBXProject.targets")
        for t in p.get("attributes", {}).get("TargetAttributes", {}):
            self.ref(t, TARGET_ISAS, "PBXProject.attributes.TargetAttributes key")
        for pr in p.get("packageReferences", []):
            self.ref(pr, PACKAGE_REF_ISAS, "PBXProject.packageReferences")
        self.source_root = os.path.normpath(os.path.join(self.project_dir, p.get("projectDirPath", "")))
        names = [self.objects[t].get("name") for t in targets if t in self.objects]
        self.check(len(names) == len(set(names)), f"target names are unique ({names})")
        apps = [t for t in targets if self.objects.get(t, {}).get("name") == APP_TARGET]
        self.check(len(apps) == 1, f"exactly one target named {APP_TARGET!r}")
        self.app_target_id = apps[0] if apps else None

    def check_config_lists(self):
        self.config_list_owner = {}
        owners = [(self.root["rootObject"], self.project)] + [
            (t, self.objects[t]) for t in self.project.get("targets", []) if t in self.objects]
        for oid, owner in owners:
            cl = owner.get("buildConfigurationList")
            label = "PBXProject" if owner is self.project else f"target {owner.get('name')!r}"
            self.check(cl not in self.config_list_owner, f"{label} has its own XCConfigurationList ({cl} is shared)")
            self.config_list_owner[cl] = oid
        for cl_id, o in self.objects.items():
            if o.get("isa") != "XCConfigurationList":
                continue
            self.check(cl_id in self.config_list_owner, f"XCConfigurationList {cl_id} belongs to the project or a target")
            names = []
            for bc in o.get("buildConfigurations", []):
                c = self.ref(bc, {"XCBuildConfiguration"}, f"XCConfigurationList {cl_id}.buildConfigurations")
                if c is not None:
                    names.append(c.get("name"))
                    self.check(isinstance(c.get("buildSettings"), dict), f"XCBuildConfiguration {bc} has buildSettings")
            self.check(sorted(names) == ["Debug", "Release"], f"XCConfigurationList {cl_id} has exactly Debug + Release (has {names})")
            self.check(o.get("defaultConfigurationName") in names,
                       f"XCConfigurationList {cl_id} defaultConfigurationName {o.get('defaultConfigurationName')!r} exists")

    def configs(self, owner):
        """name -> buildSettings for an object that owns a buildConfigurationList."""
        cl = self.objects.get(owner.get("buildConfigurationList"), {})
        out = {}
        for bc in cl.get("buildConfigurations", []):
            c = self.objects.get(bc, {})
            out[c.get("name")] = c.get("buildSettings", {})
        return out

    def check_targets(self):
        products = self.objects.get(self.project.get("productRefGroup"), {}).get("children", [])
        for tid in self.project.get("targets", []):
            t = self.objects.get(tid)
            if t is None or t.get("isa") != "PBXNativeTarget":
                continue
            name = t.get("name")
            self.ref(t.get("buildConfigurationList"), {"XCConfigurationList"}, f"target {name}.buildConfigurationList")
            phases = t.get("buildPhases", [])
            self.check(isinstance(phases, list) and phases, f"target {name} has build phases")
            kinds = []
            for ph in phases:
                o = self.ref(ph, set(PHASE_NAMES), f"target {name}.buildPhases")
                if o is not None:
                    kinds.append(o["isa"])
            for single in ("PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase"):
                self.check(kinds.count(single) == 1, f"target {name} has exactly one {single}")
            self.check(isinstance(t.get("buildRules", []), list), f"target {name}.buildRules is a list")
            for d in t.get("dependencies", []):
                self.ref(d, {"PBXTargetDependency"}, f"target {name}.dependencies")
            for d in t.get("packageProductDependencies", []):
                self.ref(d, {"XCSwiftPackageProductDependency"}, f"target {name}.packageProductDependencies")
            prod = self.ref(t.get("productReference"), {"PBXFileReference"}, f"target {name}.productReference")
            if prod is not None:
                self.check(t.get("productReference") in products, f"target {name}'s product is in the Products group")
                self.check(prod.get("sourceTree") == "BUILT_PRODUCTS_DIR", f"target {name}'s product lives in BUILT_PRODUCTS_DIR")
            if name == APP_TARGET:
                self.check(t.get("productType") == "com.apple.product-type.application", f"{name} is an application target")
                self.check(prod is not None and prod.get("path") == f"{name}.app", f"{name} produces {name}.app")
                self.check(t.get("productName") == name, f"{name}.productName is {name}")

    def check_build_phases(self):
        self.phase_of = {}
        for pid, ph in self.objects.items():
            if ph.get("isa") not in PHASE_NAMES:
                continue
            self.check(ph.get("buildActionMask") == "2147483647", f"build phase {pid} has the standard buildActionMask")
            self.check(ph.get("runOnlyForDeploymentPostprocessing") == "0", f"build phase {pid} runs on every build")
            for bf in ph.get("files", []):
                o = self.ref(bf, {"PBXBuildFile"}, f"{PHASE_NAMES[ph['isa']]} phase files")
                if o is None:
                    continue
                self.check(bf not in self.phase_of, f"PBXBuildFile {bf} is in exactly one build phase")
                self.phase_of[bf] = pid
        for bid, bf in self.objects.items():
            if bf.get("isa") != "PBXBuildFile":
                continue
            self.check(bid in self.phase_of, f"PBXBuildFile {bid} belongs to a build phase")
            has_file, has_product = "fileRef" in bf, "productRef" in bf
            self.check(has_file != has_product, f"PBXBuildFile {bid} has exactly one of fileRef / productRef")
            if has_file:
                self.ref(bf["fileRef"], FILE_LIKE, f"PBXBuildFile {bid}.fileRef")
            if has_product:
                self.ref(bf["productRef"], {"XCSwiftPackageProductDependency"}, f"PBXBuildFile {bid}.productRef")
        if self.app_target_id is None:
            return
        app = self.objects[self.app_target_id]
        in_phase, built = {}, []
        for ph in app.get("buildPhases", []):
            kind = self.objects.get(ph, {}).get("isa")
            for bf in self.objects.get(ph, {}).get("files", []):
                ref = self.objects.get(bf, {}).get("fileRef") or self.objects.get(bf, {}).get("productRef")
                in_phase.setdefault(kind, []).append(self.display_name(ref))
                built.append(ref)
        twice = sorted(set(f"{self.display_name(r)} ({r})" for r in built if built.count(r) > 1))
        self.check(not twice, f"{APP_TARGET} builds/links/copies each file or product once (more than once: {twice})")
        self.check("LocalGamesApp.swift" in in_phase.get("PBXSourcesBuildPhase", []), "LocalGamesApp.swift is compiled (Sources phase)")
        self.check("Assets.xcassets" in in_phase.get("PBXResourcesBuildPhase", []), "Assets.xcassets is in the Resources phase")
        self.check(PRIVACY_MANIFEST in in_phase.get("PBXResourcesBuildPhase", []),
                   f"{PRIVACY_MANIFEST} is in the Resources phase (copied to the app bundle root)")
        self.resources = in_phase.get("PBXResourcesBuildPhase", [])
        everywhere = [n for names in in_phase.values() for n in names]
        self.check("Info.plist" not in everywhere, "Info.plist is not in any build phase (it is processed via INFOPLIST_FILE)")
        self.check(not any(str(n).endswith(".entitlements") for n in everywhere), "the entitlements file is not in any build phase")

    def check_package(self):
        if self.app_target_id is None:
            return
        app = self.objects[self.app_target_id]
        deps = [d for d in app.get("packageProductDependencies", [])
                if self.objects.get(d, {}).get("productName") == PACKAGE_PRODUCT]
        if not self.check(len(deps) == 1, f"{PACKAGE_PRODUCT} is in {APP_TARGET}.packageProductDependencies exactly once"):
            return
        dep_id = deps[0]
        frameworks = [self.objects[p] for p in app.get("buildPhases", [])
                      if self.objects.get(p, {}).get("isa") == "PBXFrameworksBuildPhase"]
        linked = [bf for ph in frameworks for bf in ph.get("files", [])
                  if self.objects.get(bf, {}).get("productRef") == dep_id]
        self.check(len(linked) == 1, f"a PBXBuildFile with productRef {dep_id} ({PACKAGE_PRODUCT}) is in the Frameworks phase")
        package_refs = self.project.get("packageReferences", [])
        locals_ = [r for r in package_refs if self.isa(r) == "XCLocalSwiftPackageReference"
                   and self.objects[r].get("relativePath") == PACKAGE_RELATIVE_PATH]
        self.check(len(locals_) == 1, f"XCLocalSwiftPackageReference {PACKAGE_RELATIVE_PATH!r} is in the project's packageReferences")
        for oid, o in self.objects.items():
            if o.get("isa") in PACKAGE_REF_ISAS:
                self.check(oid in package_refs, f"{o['isa']} {oid} is listed in the project's packageReferences")
            if o.get("isa") == "XCSwiftPackageProductDependency" and "package" in o:
                self.check(o["package"] in package_refs, f"product dependency {oid}.package is a project package reference")
        pkg_dir = os.path.normpath(os.path.join(self.source_root, PACKAGE_RELATIVE_PATH))
        manifest = os.path.join(pkg_dir, "Package.swift")
        if self.check(os.path.isfile(manifest), f"local package manifest exists at {manifest}"):
            with open(manifest, encoding="utf-8") as f:
                text = f.read()
            m = re.search(r'\.library\(\s*name:\s*"' + re.escape(PACKAGE_PRODUCT) + r'"\s*,\s*targets:\s*\[([^\]]*)\]', text)
            self.check(m is not None, f"Package.swift declares the library product {PACKAGE_PRODUCT!r}")
            self.package_product_targets = re.findall(r'"([^"]+)"', m.group(1)) if m else []
            self.check(re.search(r'\.iOS\(\s*"26\.0"\s*\)|\.iOS\(\.v26\)', text) is not None,
                       "Package.swift supports iOS 26 (matches IPHONEOS_DEPLOYMENT_TARGET)")

    def check_groups_and_paths(self):
        self.parent = {}
        main = self.project.get("mainGroup")
        for gid, g in self.objects.items():
            if g.get("isa") not in GROUP_LIKE:
                continue
            for child in g.get("children", []):
                self.ref(child, FILE_LIKE | GROUP_LIKE, f"group {self.display_name(gid) or gid}.children")
                self.check(child not in self.parent, f"{self.display_name(child)} ({child}) is in exactly one group")
                self.parent.setdefault(child, gid)
        for oid in self.parent:     # cycle check
            seen, cur = set(), oid
            while cur in self.parent:
                if not self.check(cur not in seen, f"group hierarchy around {oid} has no cycle"):
                    break
                seen.add(cur)
                cur = self.parent[cur]
        for oid, o in self.objects.items():
            if o.get("isa") not in FILE_LIKE | GROUP_LIKE or oid == main:
                continue
            tree = o.get("sourceTree")
            self.check(tree is not None, f"{self.display_name(oid)} ({oid}) has a sourceTree")
            if tree == "<group>":
                self.check(oid in self.parent, f"{self.display_name(oid)} ({oid}) is inside a group")
            path = self.resolve(oid)
            if path is None:
                continue
            if o.get("isa") == "PBXGroup":
                self.check(os.path.isdir(path), f"group {self.display_name(oid)!r} directory exists on disk: {path}")
            else:
                self.check(os.path.exists(path), f"{self.display_name(oid)!r} exists on disk: {path}")

    def check_package_folder_reference(self):
        """XcodeGen-style navigator entry for the local package: a 'folder' file reference in a group. Optional,
        but when present it must point at the same directory as the XCLocalSwiftPackageReference."""
        pkg_dir = os.path.normpath(os.path.join(self.source_root, PACKAGE_RELATIVE_PATH))
        linked = set(bf.get("fileRef") for bf in self.objects.values() if bf.get("isa") == "PBXBuildFile")
        for oid, o in self.objects.items():
            if o.get("isa") != "PBXFileReference" or o.get("lastKnownFileType") != "folder":
                continue
            if os.path.basename(o.get("path", "").rstrip("/")) != os.path.basename(pkg_dir):
                continue
            self.check(self.resolve(oid) == pkg_dir, f"package folder reference {oid} resolves to {pkg_dir} (got {self.resolve(oid)})")
            self.check(oid not in linked, f"package folder reference {oid} is not in any build phase")

    def resolve(self, oid, depth=0):
        """Absolute on-disk path of a file reference or group, or None (built product, SDK file, orphan)."""
        if depth > 64:
            return None
        o = self.objects[oid]
        tree, path = o.get("sourceTree", "<group>"), o.get("path", "")
        if tree == "<group>":
            if oid == self.project.get("mainGroup"):
                base = self.source_root
            elif oid in self.parent:
                base = self.resolve(self.parent[oid], depth + 1)
            else:
                return None
            return None if base is None else os.path.normpath(os.path.join(base, path))
        if tree == "SOURCE_ROOT":
            return os.path.normpath(os.path.join(self.source_root, path))
        if tree == "<absolute>":
            return path
        return None

    def check_reachability(self):
        root_id = self.root["rootObject"]
        seen, stack = set(), [root_id]
        while stack:
            oid = stack.pop()
            if oid in seen or oid not in self.objects:
                continue
            seen.add(oid)
            stack.extend(s for s in _strings(self.objects[oid]) if ID_RE.match(s))
        orphans = sorted(set(self.objects) - seen)
        self.check(not orphans, f"every object is reachable from rootObject (unreachable: {orphans})")

    def expected_comment(self, oid):
        o = self.objects[oid]
        isa = o.get("isa")
        if isa == "PBXProject":
            return "Project object"
        if isa in TARGET_ISAS or isa == "XCBuildConfiguration":
            return o.get("name")
        if isa in FILE_LIKE | GROUP_LIKE:
            return self.display_name(oid) or NO_COMMENT
        if isa == "PBXBuildFile":
            ref = o.get("fileRef") or o.get("productRef")
            phase = self.objects.get(self.phase_of.get(oid), {})
            phase_name = phase.get("name") or PHASE_NAMES.get(phase.get("isa"), "?")
            return f"{self.display_name(ref)} in {phase_name}"
        if isa in PHASE_NAMES:
            return o.get("name") or PHASE_NAMES[isa]
        if isa == "XCConfigurationList":
            owner = self.config_list_owner.get(oid)
            if owner is None:
                return None
            owner_name = self.project_name if owner == self.root["rootObject"] else self.objects[owner].get("name")
            return f'Build configuration list for {self.isa(owner)} "{owner_name}"'
        if isa == "XCLocalSwiftPackageReference":
            return f'XCLocalSwiftPackageReference "{o.get("relativePath")}"'
        if isa == "XCRemoteSwiftPackageReference":
            repo = o.get("repositoryURL", "").rstrip("/").split("/")[-1]
            return f'XCRemoteSwiftPackageReference "{repo[:-4] if repo.endswith(".git") else repo}"'
        if isa == "XCSwiftPackageProductDependency":
            return o.get("productName")
        if isa in ("PBXTargetDependency", "PBXContainerItemProxy"):
            return isa
        return None

    def check_comments(self):
        bad = []
        for value, comment, line in self.annotations:
            if value not in self.objects:
                continue
            want = self.expected_comment(value)
            if want is None:
                continue
            if want is NO_COMMENT or comment != want:
                bad.append(f"line {line}: {value} /* {comment} */ should be /* {'' if want is NO_COMMENT else want} */")
        self.check(not bad, "every /* comment */ after an object ID names that object: " + "; ".join(bad))

    # -- settings ------------------------------------------------------------------------------------------
    def check_settings(self):
        if self.app_target_id is None:
            return
        app = self.objects[self.app_target_id]
        project_cfgs, target_cfgs = self.configs(self.project), self.configs(app)
        self.effective = {}
        for name in ("Debug", "Release"):
            proj, tgt = project_cfgs.get(name, {}), target_cfgs.get(name, {})
            eff = dict(proj)
            eff.update(tgt)
            self.effective[name] = eff
            for key, want in list(APP_SETTINGS.items()) + list(PER_CONFIG_SETTINGS[name].items()):
                self.check(eff.get(key) == want, f"[{name}] {key} = {want!r} (found {eff.get(key)!r})")
            for key, pattern in FORMAT_SETTINGS.items():
                val = eff.get(key)
                self.check(isinstance(val, str) and re.fullmatch(pattern, val),
                           f"[{name}] {key} is set and well-formed (found {val!r})")
            for key in TARGET_LEVEL_ONLY:
                self.check(key in tgt and key not in proj, f"[{name}] {key} is set on the app target, not the project")
            defs = eff.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "")
            self.check(("DEBUG" in str(defs)) == (name == "Debug"), f"[{name}] DEBUG compilation condition only in Debug")
            flat = json.dumps([proj, tgt])
            self.check("UIDesignRequiresCompatibility" not in flat, f"[{name}] no UIDesignRequiresCompatibility (Liquid Glass stays on)")
        for key in ("INFOPLIST_FILE", "CODE_SIGN_ENTITLEMENTS"):
            path = os.path.join(self.source_root, self.effective["Debug"].get(key, ""))
            self.check(os.path.isfile(path), f"{key} file exists: {path}")

    # -- companion files -----------------------------------------------------------------------------------
    def check_info_plist(self):
        path = os.path.join(self.source_root, APP_SETTINGS["INFOPLIST_FILE"])
        try:
            with open(path, "rb") as f:
                info = plistlib.load(f)
        except Exception as e:
            self.check(False, f"Info.plist parses: {e}")
            return
        expect = {
            "CFBundleDisplayName": "KTG",
            "CFBundleIdentifier": "$(PRODUCT_BUNDLE_IDENTIFIER)",
            "CFBundleExecutable": "$(EXECUTABLE_NAME)",
            "CFBundleName": "$(PRODUCT_NAME)",
            "CFBundlePackageType": "$(PRODUCT_BUNDLE_PACKAGE_TYPE)",
            "CFBundleShortVersionString": "$(MARKETING_VERSION)",
            "CFBundleVersion": "$(CURRENT_PROJECT_VERSION)",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleDevelopmentRegion": "$(DEVELOPMENT_LANGUAGE)",
            "LSRequiresIPhoneOS": True,
            "NSLocalNetworkUsageDescription": LOCAL_NETWORK_TEXT,
            "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"],
            # A plain launch screen in the LaunchBackground color (light and dark), so dark mode doesn't flash white.
            "UILaunchScreen": {"UIColorName": "LaunchBackground"},
            "UIApplicationSceneManifest": {"UIApplicationSupportsMultipleScenes": False},
        }
        for key, want in expect.items():
            self.check(info.get(key) == want, f"Info.plist {key} == {want!r} (found {info.get(key)!r})")
        # Nearby play is Wi-Fi only. Asking for Bluetooth the app never uses only adds a scary prompt and an App
        # Review question. Add it back only together with CoreBluetooth code.
        self.check("NSBluetoothAlwaysUsageDescription" not in info,
                   "Info.plist has no NSBluetoothAlwaysUsageDescription (nothing uses CoreBluetooth)")
        self.check(os.path.isfile(os.path.join(self.source_root, "LocalGames/Assets.xcassets/LaunchBackground.colorset/Contents.json")),
                   "Assets.xcassets has the LaunchBackground color the launch screen names")
        self.check("UIDesignRequiresCompatibility" not in info, "Info.plist has no UIDesignRequiresCompatibility key")
        # iPad: every orientation, and resizable (no UIRequiresFullScreen, deprecated in iPadOS 26). The app never
        # rotates an iPad; games letterbox instead (AppUI/ScreenLayout.swift).
        ipad = ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown",
                "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"]
        self.check(info.get("UISupportedInterfaceOrientations~ipad") == ipad,
                   f"Info.plist UISupportedInterfaceOrientations~ipad == {ipad} (found {info.get('UISupportedInterfaceOrientations~ipad')!r})")
        self.check("UIRequiresFullScreen" not in info, "Info.plist has no UIRequiresFullScreen (the iPad app is resizable)")
        services = self.expected_bonjour_services()
        self.check(info.get("NSBonjourServices") == services,
                   f"Info.plist NSBonjourServices == {services} (DirectLinkService and OlderVersionScout; found {info.get('NSBonjourServices')})")
        known = set(XCODE_PROVIDED_VARS) | set(self.effective.get("Release", {}))
        used = set(re.findall(r"\$\((\w+)\)", json.dumps(info)))
        self.check(used <= known, f"every $(VAR) in Info.plist is a build setting (unknown: {sorted(used - known)})")

    def expected_bonjour_services(self):
        """The service nearby play uses, then 1.0's, which the Join screen listens for (to say "ask them to update")."""
        package = os.path.join(self.source_root, PACKAGE_RELATIVE_PATH, "Sources")
        services = []
        for path, pattern in (("Networking/DirectLinkWire.swift", r'static let serviceType\s*=\s*"([^"]+)"'),
                              ("AppUI/OlderVersionScout.swift", r'static let legacyBonjourType\s*=\s*"_([^"]+)\._tcp"')):
            try:
                with open(os.path.join(package, path), encoding="utf-8") as f:
                    m = re.search(pattern, f.read())
            except OSError:
                m = None
            if self.check(m is not None, f"found the Bonjour service type in {path}"):
                self.check(re.fullmatch(r"[a-z0-9-]{1,15}", m.group(1)), f"Bonjour service type {m.group(1)!r} is valid")
                services.append(f"_{m.group(1)}._tcp")
        return services

    def check_entitlements(self):
        path = os.path.join(self.source_root, APP_SETTINGS["CODE_SIGN_ENTITLEMENTS"])
        try:
            with open(path, "rb") as f:
                ent = plistlib.load(f)
            self.check(isinstance(ent, dict), "entitlements file is a plist dictionary")
        except Exception as e:
            self.check(False, f"entitlements file parses: {e}")

    def check_privacy_manifest(self):
        path = os.path.join(self.source_root, "LocalGames", PRIVACY_MANIFEST)
        try:
            with open(path, "rb") as f:
                manifest = plistlib.load(f)
        except Exception as e:
            self.check(False, f"{PRIVACY_MANIFEST} parses: {e}")
            return
        self.check(isinstance(manifest, dict), f"{PRIVACY_MANIFEST} is a plist dictionary")
        if not isinstance(manifest, dict):
            return
        self.check(manifest.get("NSPrivacyTracking") is False, f"{PRIVACY_MANIFEST}: NSPrivacyTracking is false")
        self.check(manifest.get("NSPrivacyTrackingDomains") == [], f"{PRIVACY_MANIFEST}: no tracking domains")
        self.check(isinstance(manifest.get("NSPrivacyCollectedDataTypes"), list),
                   f"{PRIVACY_MANIFEST}: NSPrivacyCollectedDataTypes is an array")
        apis = manifest.get("NSPrivacyAccessedAPITypes")
        self.check(isinstance(apis, list), f"{PRIVACY_MANIFEST}: NSPrivacyAccessedAPITypes is an array")
        for entry in apis if isinstance(apis, list) else []:
            category = entry.get("NSPrivacyAccessedAPIType") if isinstance(entry, dict) else None
            reasons = entry.get("NSPrivacyAccessedAPITypeReasons") if isinstance(entry, dict) else None
            allowed = PRIVACY_REASONS.get(category, set())
            self.check(category in PRIVACY_REASONS and isinstance(reasons, list) and reasons
                       and all(r in allowed for r in reasons),
                       f"{PRIVACY_MANIFEST}: {category} has valid reason codes (found {reasons})")

    def _json(self, path):
        try:
            with open(path, encoding="utf-8") as f:
                return json.load(f)
        except Exception as e:
            self.check(False, f"{os.path.relpath(path, self.source_root)} is valid JSON: {e}")
            return None

    def check_assets(self):
        catalog = os.path.join(self.source_root, "LocalGames/Assets.xcassets")
        top = self._json(os.path.join(catalog, "Contents.json"))
        self.check(top is not None and top.get("info", {}).get("version") == 1, "Assets.xcassets/Contents.json has info.version 1")
        icon_name = self.effective["Debug"].get("ASSETCATALOG_COMPILER_APPICON_NAME")
        iconset = os.path.join(catalog, f"{icon_name}.appiconset")
        icon_composer = f"{icon_name}.icon"
        has_icon_file = icon_composer in getattr(self, "resources", [])
        self.check(os.path.isdir(iconset) or has_icon_file,
                   f"app icon {icon_name!r} exists: {icon_name}.appiconset in Assets.xcassets, or an Icon Composer "
                   f"{icon_composer} in the Resources phase")
        icon = self._json(os.path.join(iconset, "Contents.json")) if os.path.isdir(iconset) else None
        if icon is not None:
            images = icon.get("images", [])
            self.check(any(i.get("idiom") == "universal" and i.get("platform") == "ios" and i.get("size") == "1024x1024"
                           for i in images), f"{icon_name}.appiconset has a universal iOS 1024x1024 slot")
            for i in images:
                if "filename" in i:
                    self.check(os.path.isfile(os.path.join(catalog, f"{icon_name}.appiconset", i["filename"])),
                               f"app icon image {i['filename']} exists")
        accent_name = self.effective["Debug"].get("ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME")
        accent = self._json(os.path.join(catalog, f"{accent_name}.colorset", "Contents.json"))
        if accent is not None:
            colors = accent.get("colors", [])
            self.check(colors, f"{accent_name}.colorset defines at least one color")
            for c in colors:
                comps = c.get("color", {}).get("components", {})
                ok = set(comps) == {"red", "green", "blue", "alpha"} and all(0 <= float(v) <= 1 for v in comps.values())
                self.check(ok, f"{accent_name}.colorset color components are valid sRGB 0...1 values")

    def check_scheme(self):
        path = os.path.join(self.xcodeproj, "xcshareddata/xcschemes", f"{APP_TARGET}.xcscheme")
        try:
            scheme = ET.parse(path).getroot()
        except Exception as e:
            self.check(False, f"shared scheme parses: {e}")
            return
        app = self.objects.get(self.app_target_id, {})
        product = self.objects.get(app.get("productReference"), {}).get("path")
        refs = scheme.findall(".//BuildableReference")
        self.check(len(refs) >= 2, "scheme references the app target for build and run")
        for r in refs:
            self.check(r.get("BlueprintIdentifier") == self.app_target_id, f"scheme BlueprintIdentifier is the {APP_TARGET} target ID")
            self.check(r.get("BlueprintName") == APP_TARGET and r.get("BuildableName") == product,
                       f"scheme BuildableReference names {APP_TARGET} / {product}")
            self.check(r.get("ReferencedContainer") == f"container:{self.project_name}.xcodeproj", "scheme container is this project")
        entry = scheme.find("./BuildAction/BuildActionEntries/BuildActionEntry")
        for flag in ("buildForRunning", "buildForArchiving", "buildForProfiling"):
            self.check(entry is not None and entry.get(flag) == "YES", f"scheme build entry has {flag}=YES")
        configs = set(self.configs(app))
        for action, want in (("LaunchAction", "Debug"), ("ArchiveAction", "Release"), ("ProfileAction", "Release"),
                             ("TestAction", "Debug"), ("AnalyzeAction", "Debug")):
            node = scheme.find(action)
            self.check(node is not None and node.get("buildConfiguration") == want and want in configs,
                       f"scheme {action} uses the {want} configuration")
        self.check(scheme.find("LaunchAction/BuildableProductRunnable") is not None, "scheme Run launches the app")

    def check_workspace(self):
        path = os.path.join(self.xcodeproj, "project.xcworkspace/contents.xcworkspacedata")
        try:
            ws = ET.parse(path).getroot()
        except Exception as e:
            self.check(False, f"project.xcworkspace/contents.xcworkspacedata parses: {e}")
            return
        self.check(ws.tag == "Workspace" and [f.get("location") for f in ws.findall("FileRef")] == ["self:"],
                   "embedded workspace references only self:")

    def check_app_source(self):
        path = os.path.join(self.source_root, "LocalGames/LocalGamesApp.swift")
        with open(path, encoding="utf-8") as f:
            src = f.read()
        imports = re.findall(r"^import (\w+)\s*$", src, re.M)
        self.check(imports == ["SwiftUI", "AppUI", "GameCatalog"], f"LocalGamesApp.swift imports SwiftUI, AppUI, GameCatalog (found {imports})")
        product_targets = getattr(self, "package_product_targets", [])
        for module in imports[1:]:
            self.check(module in product_targets, f"module {module} is part of the {PACKAGE_PRODUCT} product {product_targets}")
        self.check(re.search(r"@main\s+struct LocalGamesApp: App\s*\{", src), "LocalGamesApp is the @main App")
        self.check(re.search(r"WindowGroup\s*\{\s*RootView\(games: GameCatalog\.all\)\s*\}", src), "WindowGroup shows RootView(games: GameCatalog.all)")
        self.check(src.count("{") == src.count("}") and src.count("(") == src.count(")"), "LocalGamesApp.swift brackets balance")

    def check_project_yml(self):
        path = os.path.join(self.app_dir, "project.yml")
        if not self.check(os.path.isfile(path), "App/project.yml (XcodeGen spec) exists"):
            return
        with open(path, encoding="utf-8") as f:
            yml = f.read()
        self.check("\t" not in yml, "project.yml uses spaces, not tabs (YAML)")
        self.check(re.search(r"^name:\s*" + re.escape(self.project_name) + r"\s*$", yml, re.M), f"project.yml name is {self.project_name}")
        self.check(re.search(r"^\s+path:\s*" + re.escape(PACKAGE_RELATIVE_PATH) + r"\s*$", yml, re.M), "project.yml declares the local package path")
        self.check(re.search(r"^\s+- package:\s*" + PACKAGE_PRODUCT + r"\s*\n\s+product:\s*" + PACKAGE_PRODUCT, yml, re.M),
                   f"project.yml links product {PACKAGE_PRODUCT}")
        self.check(re.search(r"^  " + APP_TARGET + r":\s*\n\s+type:\s*application\s*\n\s+platform:\s*iOS", yml, re.M),
                   f"project.yml declares the {APP_TARGET} iOS application target")
        target = self.configs(self.objects[self.app_target_id])["Debug"]
        for key, value in target.items():
            if key in FORMAT_SETTINGS:
                # The README tells the user to change these in Xcode (team, bundle id, version, build number),
                # so the two files are allowed to differ; regenerating from project.yml resets them.
                self.check(re.search(r"^\s+" + key + r":", yml, re.M), f"project.yml target sets {key}")
                continue
            if isinstance(value, list):
                block = re.search(r"^(\s+)" + key + r":\s*\n((?:\1  - .*\n)+)", yml, re.M)
                got = [v.strip().strip('"') for v in re.findall(r"- (.*)", block.group(2))] if block else None
            else:
                found = re.findall(r"^\s+" + key + r":\s*(.*?)\s*$", yml, re.M)
                got = found[0].strip('"') if len(set(found)) == 1 else found
            self.check(got == value, f"project.yml target setting {key} == {value!r} (found {got!r})")
        for name, settings in self.configs(self.project).items():
            for key in ("IPHONEOS_DEPLOYMENT_TARGET", "SWIFT_OPTIMIZATION_LEVEL", "DEBUG_INFORMATION_FORMAT", "SDKROOT",
                        "SUPPORTED_PLATFORMS", "ENABLE_USER_SCRIPT_SANDBOXING"):
                self.check(re.search(r"^\s+" + key + r':\s*"?' + re.escape(settings.get(key, "<unset>")) + r'"?\s*$', yml, re.M),
                           f"project.yml has project setting {key} = {settings.get(key)!r} ({name})")


# --------------------------------------------------------------------------------------------------------------
# Self test: every corruption below must be caught.
# --------------------------------------------------------------------------------------------------------------

def self_test(xcodeproj):
    with open(os.path.join(xcodeproj, "project.pbxproj"), encoding="utf-8") as f:
        good = f.read()
    baseline = Checker(xcodeproj, good).run()
    assert not baseline.failures, "baseline must pass:\n" + "\n".join(baseline.failures)

    def by_id(n):
        return "4C4700002E8F0000000000" + n

    mutations = [
        ("dangling fileRef", (f"fileRef = {by_id('06')}", f"fileRef = {by_id('FF')}"), "missing: ['4C4700002E8F0000000000FF']"),
        ("package not in packageReferences",
         (f"\t\t\t\t{by_id('17')} /* XCLocalSwiftPackageReference \"../Packages/LocalGamesKit\" */,\n", ""), "packageReferences"),
        ("product not linked in Frameworks phase", (f"\t\t\t\t{by_id('0C')} /* LocalGamesKit in Frameworks */,\n", ""), "Frameworks phase"),
        ("product missing from packageProductDependencies", (f"\t\t\t\t{by_id('18')} /* LocalGamesKit */,\n", ""), "packageProductDependencies"),
        ("wrong comment", ("/* LocalGamesApp.swift in Sources */,", "/* Assets.xcassets in Sources */,"), "comment"),
        ("file missing on disk", ("path = LocalGamesApp.swift;", "path = Missing.swift;"), "exists on disk"),
        ("group path missing on disk", ("path = LocalGames;", "path = LocalGamez;"), "exists on disk"),
        ("syntax error", ("isa = PBXGroup;\n", "isa = PBXGroup\n"), "does not parse"),
        ("duplicate object", ("/* End PBXFileReference section */",
                              f"\t\t{by_id('06')} = {{isa = PBXFileReference; path = X.swift; sourceTree = \"<group>\"; }};\n"
                              "/* End PBXFileReference section */"), "duplicate key"),
        ("unreachable object", ("/* End PBXFileReference section */",
                                f"\t\t{by_id('99')} /* Orphan.swift */ = {{isa = PBXFileReference; path = Orphan.swift; sourceTree = \"<group>\"; }};\n"
                                "/* End PBXFileReference section */"), "unreachable"),
        ("rootObject is not a project", (f"rootObject = {by_id('01')}", f"rootObject = {by_id('10')}"), "PBXProject"),
        ("target shares the project's config list",
         (f"buildConfigurationList = {by_id('12')}", f"buildConfigurationList = {by_id('11')}"), "XCConfigurationList"),
        ("build phase points at a file reference", (f"{by_id('0A')} /* LocalGamesApp.swift in Sources */,",
                                                    f"{by_id('06')} /* LocalGamesApp.swift */,"), "PBXBuildFile"),
        ("package folder reference moved", ("path = ../Packages/LocalGamesKit; sourceTree = SOURCE_ROOT;",
                                            "path = ../LocalGamesKit; sourceTree = SOURCE_ROOT;"), "LocalGamesKit"),
        ("deployment target", ("IPHONEOS_DEPLOYMENT_TARGET = 26.0;", "IPHONEOS_DEPLOYMENT_TARGET = 18.0;"), "IPHONEOS_DEPLOYMENT_TARGET"),
        ("swift 6 moved to the project", ("SWIFT_OPTIMIZATION_LEVEL = \"-Onone\";",
                                          "SWIFT_OPTIMIZATION_LEVEL = \"-Onone\";\n\t\t\t\tSWIFT_VERSION = 6.0;"), "not the project"),
        ("Info.plist in Resources", (f"{by_id('0B')} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {by_id('07')}",
                                     f"{by_id('0B')} /* Info.plist in Resources */ = {{isa = PBXBuildFile; fileRef = {by_id('08')}"),
         "Info.plist is not in any build phase"),
        ("same file compiled twice",
         [(f"{by_id('0A')} /* LocalGamesApp.swift in Sources */,\n",
           f"{by_id('0A')} /* LocalGamesApp.swift in Sources */,\n\t\t\t\t{by_id('9A')} /* LocalGamesApp.swift in Sources */,\n"),
          ("/* End PBXBuildFile section */",
           f"\t\t{by_id('9A')} /* LocalGamesApp.swift in Sources */ = {{isa = PBXBuildFile; "
           f"fileRef = {by_id('06')} /* LocalGamesApp.swift */; }};\n/* End PBXBuildFile section */")], "more than once"),
        ("privacy manifest not copied", (f"\t\t\t\t{by_id('1C')} /* PrivacyInfo.xcprivacy in Resources */,\n", ""),
         "PrivacyInfo.xcprivacy is in the Resources phase"),
        ("objectVersion is not a number", ("objectVersion = 56;", "objectVersion = (56);"), "objectVersion"),
    ]
    # Edits the README tells the user to make in Xcode: the checker must stay green after each one.
    allowed_edits = [
        ("team chosen in Signing & Capabilities", ('DEVELOPMENT_TEAM = "";', "DEVELOPMENT_TEAM = ABCDE12345;")),
        ("bundle id changed", ("com.jmb.ktg", "com.yourname.ktg")),
        ("build number bumped", ("CURRENT_PROJECT_VERSION = 1;", "CURRENT_PROJECT_VERSION = 2;")),
        ("version bumped", ("MARKETING_VERSION = 1.0;", "MARKETING_VERSION = 1.1;")),
        ("package 'Packages' group deleted in Xcode",
         (f"\t\t\t\t{by_id('19')} /* Packages */,\n", "")),
        ("product dependency written with a package key",
         ("isa = XCSwiftPackageProductDependency;\n",
          f"isa = XCSwiftPackageProductDependency;\n\t\t\tpackage = {by_id('17')} /* XCLocalSwiftPackageReference \"../Packages/LocalGamesKit\" */;\n")),
    ]
    failed = []
    for name, edits, needle in mutations:
        mutated, missing = good, None
        for old, new in edits if isinstance(edits, list) else [edits]:
            if mutated.count(old) < 1:
                missing = old
                break
            mutated = mutated.replace(old, new, 1)
        if missing is not None:
            failed.append(f"{name}: mutation anchor not found: {missing!r}")
            continue
        bad = Checker(xcodeproj, mutated).run()
        if not any(needle in m for m in bad.failures):
            failed.append(f"{name}: expected a failure mentioning {needle!r}, got {bad.failures}")
        else:
            print(f"  caught: {name}")
    for name, (old, new) in allowed_edits:
        if good.count(old) < 1:
            failed.append(f"{name}: edit anchor not found: {old!r}")
            continue
        edited = good.replace(old, new)
        if name.startswith("package 'Packages' group deleted"):
            edited = re.sub(r"\t\t" + by_id("19") + r" /\* Packages \*/ = \{.*?\n\t\t\};\n", "", edited, flags=re.S)
            edited = re.sub(r"\t\t" + by_id("1A") + r" /\* LocalGamesKit \*/ = \{[^\n]*\n", "", edited)
        result = Checker(xcodeproj, edited).run()
        if result.failures:
            failed.append(f"{name}: expected no failures, got {result.failures}")
        else:
            print(f"  allowed: {name}")
    # Parser unit checks.
    parsed = Parser('// !$*UTF8*$!\n{ a = "x\\"y"; b = ( c, "d e", ); /* note */ f = g /* label */; }').parse()
    if parsed != {"a": 'x"y', "b": ["c", "d e"], "f": "g"}:
        failed.append(f"parser: unexpected result {parsed}")
    if failed:
        print("SELF-TEST FAILED:\n  " + "\n  ".join(failed))
        return 1
    print(f"self-test passed: {len(mutations)} corruptions caught, {len(allowed_edits)} README edits accepted, "
          f"baseline clean ({len(baseline.results)} checks)")
    return 0


def main(argv):
    verbose = "-v" in argv
    args = [a for a in argv if not a.startswith("-")]
    here = os.path.dirname(os.path.abspath(__file__))
    xcodeproj = args[0] if args else os.path.join(here, "..", "App", "LocalGames.xcodeproj")
    if "--self-test" in argv:
        return self_test(xcodeproj)
    checker = Checker(xcodeproj).run()
    if verbose:
        for ok, message in checker.results:
            print(("PASS  " if ok else "FAIL  ") + message)
    for message in checker.failures:
        if not verbose:
            print("FAIL  " + message)
    total, bad = len(checker.results), len(checker.failures)
    print(f"{os.path.relpath(os.path.abspath(xcodeproj))}: {total - bad}/{total} checks passed")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
