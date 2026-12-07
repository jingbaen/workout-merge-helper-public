"""Generate a dependency-free Xcode project for the installation probe."""
from pathlib import Path
import hashlib
import json
import subprocess

ROOT = Path(__file__).resolve().parent
PROJECT = ROOT / "build" / "WorkoutMerge.xcodeproj"

def ident(name):
    return hashlib.sha256(name.encode()).hexdigest()[:24].upper()

def q(value):
    return json.dumps(str(value), ensure_ascii=False)

def generate():
    sdk_major = int(subprocess.check_output(["xcrun", "--sdk", "iphoneos", "--show-sdk-version"], text=True).strip().split(".")[0])
    subprocess.run(["swift", str(ROOT / "generate_app_icon.swift"),
                    str(ROOT / "App" / "Assets.xcassets" / "AppIcon.appiconset")], check=True)
    PROJECT.mkdir(parents=True, exist_ok=True)
    objects = []
    def obj(name, value):
        objects.append(f'{ident(name)} = {{ {value} }};')
        return ident(name)
    refs, builds = [], []
    for path in sorted(list((ROOT / "App").glob("*.swift")) + list((ROOT / "Core").glob("*.swift"))):
        ref = obj(path.name, f'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {q("../" + path.relative_to(ROOT).as_posix())}; sourceTree = SOURCE_ROOT;')
        build = obj("build:" + path.name, f'isa = PBXBuildFile; fileRef = {ref};')
        refs.append(ref); builds.append(build)
    product = obj("product", 'isa = PBXFileReference; explicitFileType = wrapper.application; path = WorkoutMerge.app; sourceTree = BUILT_PRODUCTS_DIR;')
    testproduct = obj("testproduct", 'isa = PBXFileReference; explicitFileType = wrapper.cfbundle; path = WorkoutMergeUITests.xctest; sourceTree = BUILT_PRODUCTS_DIR;')
    testref = obj("testref", 'isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = "../UITests/ColdStartUITests.swift"; sourceTree = SOURCE_ROOT;')
    testbuild = obj("testbuild", f'isa = PBXBuildFile; fileRef = {testref};')
    testsources = obj("testsources", f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({testbuild}); runOnlyForDeploymentPostprocessing = 0;')
    sources = obj("sources", f'isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({",".join(builds)}); runOnlyForDeploymentPostprocessing = 0;')
    assetref = obj("assets", 'isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = "../App/Assets.xcassets"; sourceTree = SOURCE_ROOT;')
    assetbuild = obj("assetsbuild", f'isa = PBXBuildFile; fileRef = {assetref};')
    resources = obj("resources", f'isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({assetbuild}); runOnlyForDeploymentPostprocessing = 0;')
    refs.append(assetref)
    group = obj("group", f'isa = PBXGroup; children = ({",".join(refs + [testref, ident("products")])}); sourceTree = "<group>";')
    obj("products", f'isa = PBXGroup; children = ({product},{testproduct}); name = Products; sourceTree = "<group>";')
    configs = []
    for mode in ["Debug", "Release"]:
        settings = {
            "PRODUCT_BUNDLE_IDENTIFIER": "com.workoutmerge.helper.probe",
            "PRODUCT_NAME": "WorkoutMerge", "SDKROOT": "iphoneos",
            "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SWIFT_VERSION": "5.0",
            "TARGETED_DEVICE_FAMILY": "1", "CODE_SIGN_ENTITLEMENTS": "../App/WorkoutMerge.entitlements",
            "INFOPLIST_FILE": "../App/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
            "SWIFT_OPTIMIZATION_LEVEL": "-Onone" if mode == "Debug" else "-O",
            "ENABLE_BITCODE": "NO", "SUPPORTED_PLATFORMS": "iphoneos iphonesimulator",
            "CLANG_ENABLE_MODULES": "YES", "SWIFT_EMIT_LOC_STRINGS": "YES"
            , "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "HAS_WORKOUT_ZONES" if sdk_major >= 27 else ""
            , "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon"
        }
        configs.append(obj(mode, f'isa = XCBuildConfiguration; name = {mode}; buildSettings = {{' + "".join(f'{k} = {q(v)};' for k, v in settings.items()) + '};'))
    configlist = obj("configs", f'isa = XCConfigurationList; buildConfigurations = ({",".join(configs)}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    target = obj("target", f'isa = PBXNativeTarget; buildConfigurationList = {configlist}; buildPhases = ({sources},{resources}); buildRules = (); dependencies = (); name = WorkoutMerge; productName = WorkoutMerge; productReference = {product}; productType = "com.apple.product-type.application";')
    testsettings = {
        "PRODUCT_BUNDLE_IDENTIFIER": "com.workoutmerge.helper.uitests", "PRODUCT_NAME": "WorkoutMergeUITests",
        "TEST_TARGET_NAME": "WorkoutMerge", "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
        "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "TARGETED_DEVICE_FAMILY": "1",
        "GENERATE_INFOPLIST_FILE": "YES", "CLANG_ENABLE_MODULES": "YES",
        "LD_RUNPATH_SEARCH_PATHS": "$(inherited) @executable_path/Frameworks @loader_path/Frameworks"
    }
    testcfg = obj("testcfg", 'isa = XCBuildConfiguration; name = Release; buildSettings = {' + ''.join(f'{k} = {q(v)};' for k, v in testsettings.items()) + '};')
    testconfigs = obj("testconfigs", f'isa = XCConfigurationList; buildConfigurations = ({testcfg}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    proxy = obj("testproxy", f'isa = PBXContainerItemProxy; containerPortal = {ident("project")}; proxyType = 1; remoteGlobalIDString = {target}; remoteInfo = WorkoutMerge;')
    dependency = obj("testdependency", f'isa = PBXTargetDependency; target = {target}; targetProxy = {proxy};')
    testtarget = obj("testtarget", f'isa = PBXNativeTarget; buildConfigurationList = {testconfigs}; buildPhases = ({testsources}); buildRules = (); dependencies = ({dependency}); name = WorkoutMergeUITests; productName = WorkoutMergeUITests; productReference = {testproduct}; productType = "com.apple.product-type.bundle.ui-testing";')
    projectcfg = obj("projectcfg", 'isa = XCBuildConfiguration; name = Release; buildSettings = {};')
    projectlist = obj("projectlist", f'isa = XCConfigurationList; buildConfigurations = ({projectcfg}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release;')
    obj("project", f'isa = PBXProject; buildConfigurationList = {projectlist}; compatibilityVersion = "Xcode 14.0"; developmentRegion = zh_CN; hasScannedForEncodings = 0; knownRegions = (en, zh_CN, Base); mainGroup = {group}; productRefGroup = {ident("products")}; projectDirPath = ""; projectRoot = ""; targets = ({target},{testtarget});')
    text = '// !$*UTF8*$!\n{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {\n' + '\n'.join(objects) + f'\n}}; rootObject = {ident("project")}; }}\n'
    (PROJECT / 'project.pbxproj').write_text(text, encoding='utf-8')
    schemes = PROJECT / 'xcshareddata' / 'xcschemes'
    schemes.mkdir(parents=True, exist_ok=True)
    def buildref(identifier, product, name):
        return f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{identifier}" BuildableName="{product}" BlueprintName="{name}" ReferencedContainer="container:WorkoutMerge.xcodeproj"/>'
    appref = buildref(target, 'WorkoutMerge.app', 'WorkoutMerge')
    uitestref = buildref(testtarget, 'WorkoutMergeUITests.xctest', 'WorkoutMergeUITests')
    scheme = f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="1540" version="1.3">
<BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
<BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{appref}</BuildActionEntry>
<BuildActionEntry buildForTesting="YES" buildForRunning="NO" buildForProfiling="NO" buildForArchiving="NO" buildForAnalyzing="NO">{uitestref}</BuildActionEntry>
</BuildActionEntries></BuildAction>
<TestAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables><TestableReference skipped="NO">{uitestref}</TestableReference></Testables></TestAction>
<LaunchAction buildConfiguration="Release" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.IDEFoundation.Launcher.LLDB" launchStyle="0"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></LaunchAction>
<AnalyzeAction buildConfiguration="Release"/><ArchiveAction buildConfiguration="Release"/>
</Scheme>
'''
    (schemes / 'WorkoutMerge.xcscheme').write_text(scheme, encoding='utf-8')
    print(PROJECT)

if __name__ == '__main__':
    generate()
