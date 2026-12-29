#!/usr/bin/env python3
"""Cross-language parity, Package.swift manifest, and version-lockstep tests."""
from __future__ import annotations

from fractions import Fraction
import importlib.util
from pathlib import Path
import plistlib
import re
import unittest
from typing import Dict, List, Set

REPO_ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = REPO_ROOT / "Tests" / "Fixtures" / "reference_scanner.py"
MODEL_CLASS_SWIFT = REPO_ROOT / "Sources" / "Core_ModelClass.swift"
NATIVE_SCANNER_CORE_SWIFT = REPO_ROOT / "Sources" / "Core_NativeScanner.swift"
NATIVE_SCANNER_IO_SWIFT = REPO_ROOT / "Sources" / "NativeUsageScanner.swift"
PACKAGE_SWIFT = REPO_ROOT / "Package.swift"
INFO_PLIST = REPO_ROOT / "Info.plist"
QUOTA_SERVICE_SWIFT = REPO_ROOT / "Sources" / "QuotaService.swift"


def _load_analyze_usage():
    spec = importlib.util.spec_from_file_location("analyze_usage_parity", str(SCRIPT_PATH))
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


au = _load_analyze_usage()


def _parse_swift_array(text: str, label: str) -> List[str]:
    m = re.search(rf"{label}:\s*\[(.*?)\]", text, re.DOTALL)
    assert m is not None, f"Could not find `{label}: [...]` in Package.swift"
    return re.findall(r'"([^"]+\.swift)"', m.group(1))


class TestCrossLanguageParity(unittest.TestCase):
    def test_model_class_order_and_cases_match_swift(self) -> None:
        swift_src = MODEL_CLASS_SWIFT.read_text(encoding="utf-8")
        # Extract `case <ident> = "<raw>"` declarations inside ModelClass in source order
        enum_body = swift_src.split("public enum ModelClass:", 1)[1].split("public var displayName", 1)[0]
        swift_cases = tuple(re.findall(r'case\s+\w+\s*=\s*"([a-z]+)"', enum_body))
        self.assertEqual(swift_cases, au.MODEL_CLASSES)

    def test_classification_parity_fixtures(self) -> None:
        fixtures = [
            ("gemini-4-carbon-high", "carbon"),
            ("gemini-pro-orchestrator", "carbon"),
            ("Orchestrator (Carbon)", "carbon"),
            ("gemini-4-argon-medium", "argon"),
            ("gemini-pro-orchestrator-argon", "argon"),
            ("Orchestrator (Argon)", "argon"),
            ("gemini-4-neon-xhigh", "neon"),
            ("gemini-pro-orchestrator-neon", "neon"),
            ("Orchestrator (Neon)", "neon"),
            ("gemini-4-hydrogen-high", "hydrogen"),
            ("gemini-flash-worker-agy", "hydrogen"),
            ("gemini-3.8-flash-high", "flash"),
            ("gemini-2.5-flash-lite", "flash"),
            ("claude-opus-5-5-high", "claude"),
            ("claude-sonnet-4-6", "claude"),
            ("gpt-oss-120b-medium", "other"),
        ]
        for raw, expected in fixtures:
            self.assertEqual(au.classify_model(raw), expected, msg=f"classify_model({raw!r})")

    def test_version_lockstep(self) -> None:
        with open(INFO_PLIST, "rb") as f:
            plist = plistlib.load(f)
        short_version = str(plist["CFBundleShortVersionString"])
        bundle_version = str(plist["CFBundleVersion"])
        self.assertEqual(short_version, bundle_version)
        self.assertEqual(au.__version__, short_version)

        quota_src = QUOTA_SERVICE_SWIFT.read_text(encoding="utf-8")
        m = re.search(r'CFBundleShortVersionString[^\n]*\?\?\s*"([^"]+)"', quota_src)
        self.assertIsNotNone(m, "Fallback appVersion not found in Sources/QuotaService.swift")
        self.assertEqual(m.group(1), short_version)

        native_core_src = NATIVE_SCANNER_CORE_SWIFT.read_text(encoding="utf-8")
        m_native = re.search(r'public\s+static\s+let\s+version\s*=\s*"([^"]+)"', native_core_src)
        self.assertIsNotNone(m_native, "NativeScannerLogic.version not found in Sources/Core_NativeScanner.swift")
        assert m_native is not None
        self.assertEqual(m_native.group(1), short_version)

    def test_zero_python_runtime_and_no_usage_script_client(self) -> None:
        self.assertFalse(
            (REPO_ROOT / "Sources" / "UsageScriptClient.swift").exists(),
            "Sources/UsageScriptClient.swift must not exist in zero-Python v3.0+",
        )
        resources_dir = REPO_ROOT / "Resources"
        if resources_dir.exists():
            py_files = sorted(str(p.relative_to(REPO_ROOT)) for p in resources_dir.rglob("*.py"))
            self.assertEqual(py_files, [], f"Zero .py files may exist under Resources/: {py_files}")
        self.assertTrue(SCRIPT_PATH.is_file(), "Golden Oracle fixture Tests/Fixtures/reference_scanner.py is missing")
        self.assertTrue(NATIVE_SCANNER_CORE_SWIFT.is_file(), "Sources/Core_NativeScanner.swift is missing")
        self.assertTrue(NATIVE_SCANNER_IO_SWIFT.is_file(), "Sources/NativeUsageScanner.swift is missing")

    def test_native_scanner_cache_v4_and_fallback_pricing_parity(self) -> None:
        native_core_src = NATIVE_SCANNER_CORE_SWIFT.read_text(encoding="utf-8")
        self.assertRegex(
            native_core_src,
            r"public\s+static\s+let\s+scanCacheFormatVersion\s*:\s*UInt32\s*=\s*4\b",
            msg="Core_NativeScanner.swift must define scanCacheFormatVersion: UInt32 = 4",
        )
        m_tbl = re.search(
            r"public\s+static\s+let\s+fallbackClassPricing\s*:\s*\[ModelClass\s*:\s*NativeTokenRates\]\s*=\s*\[(.*?)\]",
            native_core_src,
            re.DOTALL,
        )
        self.assertIsNotNone(m_tbl, "NativePricingCatalog.fallbackClassPricing not found in Core_NativeScanner.swift")
        assert m_tbl is not None

        rate_pat = re.compile(
            r"\.(\w+)\s*:\s*NativeTokenRates\(\s*"
            r"inputPerM:\s*([0-9.]+)\s*,\s*"
            r"outputPerM:\s*([0-9.]+)\s*,\s*"
            r"cacheWritePerM:\s*([0-9.]+)\s*,\s*"
            r"cacheReadPerM:\s*([0-9.]+)\s*\)"
        )
        swift_rates: Dict[str, Dict[str, Fraction]] = {}
        for m in rate_pat.finditer(m_tbl.group(1)):
            cls = m.group(1)
            self.assertNotIn(cls, swift_rates, f"Duplicate fallbackClassPricing entry for .{cls}")
            swift_rates[cls] = {
                "input": Fraction(m.group(2)),
                "output": Fraction(m.group(3)),
                "cache_write": Fraction(m.group(4)),
                "cache_read": Fraction(m.group(5)),
            }

        self.assertEqual(set(swift_rates.keys()), set(au.MODEL_CLASSES))
        for cls in au.MODEL_CLASSES:
            py_rates = au.FALLBACK_PRICING[cls]
            for ch in ("input", "output", "cache_write", "cache_read"):
                self.assertEqual(
                    swift_rates[cls][ch],
                    Fraction(str(py_rates[ch])),
                    msg=f"NativePricingCatalog.fallbackClassPricing[.{cls}].{ch} drifts from reference_scanner.py",
                )

    def test_package_swift_covers_all_sources(self) -> None:
        pkg_text = PACKAGE_SWIFT.read_text(encoding="utf-8")
        pkg_sources: Set[str] = set(_parse_swift_array(pkg_text, "sources"))
        pkg_exclude: Set[str] = set(_parse_swift_array(pkg_text, "exclude"))

        actual_files: Set[str] = {p.name for p in (REPO_ROOT / "Sources").glob("*.swift")}
        expected_core: Set[str] = {name for name in actual_files if name.startswith("Core_")}
        expected_app: Set[str] = actual_files - expected_core

        self.assertEqual(pkg_sources, expected_core)
        self.assertEqual(pkg_exclude, expected_app)
        self.assertTrue(pkg_sources.isdisjoint(pkg_exclude))

    def test_core_files_are_foundation_only(self) -> None:
        forbidden_import = re.compile(
            r"^\s*import\s+(AppKit|Cocoa|SwiftUI|CoreGraphics|Combine|SQLite3)\b",
            re.MULTILINE,
        )
        cgfloat_tok = re.compile(r"\bCGFloat\b")
        forbidden_io = re.compile(
            r"\b(FileManager|UserDefaults|URLSession|NSTask)\b|Darwin\.(open|write|close|rename|unlink)\b"
        )
        for p in sorted((REPO_ROOT / "Sources").glob("Core_*.swift")):
            lines = p.read_text(encoding="utf-8").splitlines()
            code_only = "\n".join(line.split("//", 1)[0] for line in lines)
            self.assertIsNone(
                forbidden_import.search(code_only),
                msg=f"{p.name} imports forbidden UI/App framework",
            )
            self.assertIsNone(
                cgfloat_tok.search(code_only),
                msg=f"{p.name} must use Double, not CGFloat",
            )
            self.assertIsNone(
                forbidden_io.search(code_only),
                msg=f"{p.name} violates AGENTS.md Core Purity (no FileManager/UserDefaults/URLSession/POSIX file I/O in Core_*.swift)",
            )

    def test_localization_key_and_format_parity(self) -> None:
        sources = REPO_ROOT / "Sources"
        marker = re.compile(r"^[ \t]*let i18n\w*: \[AppLanguage: \[String: String\]\] = \[", re.MULTILINE)
        locale_names = {"en", "zhHans", "zhHant", "ja"}
        # Read only dictionary literals. Keep escaped quotes, brackets and // inside strings intact.
        string = r'"((?:\\.|[^"\\])*)"'
        skip = re.compile(r"(?:\s+|,|//[^\n]*)*")
        locale_re = re.compile(r"\.(\w+)\s*:\s*\[\s*(:\s*\])?")
        entry_re = re.compile(rf"{string}\s*:\s*{string}")
        spec_re = re.compile(r"%%|%(?:\d+\$)?[-+ #0]*(?:\d+)?(?:\.\d+)?(?:ll|l|h|hh|z|t|j)?[@dDuUxXoOfeEgGcCsSp]")

        def parse_table(src: str, start: int, name: str) -> Dict[str, Dict[str, str]]:
            locales: Dict[str, Dict[str, str]] = {}
            current = None
            pos = start
            while True:
                pos = skip.match(src, pos).end()
                if src.startswith("]", pos):
                    if current is None:
                        return locales
                    current = None
                    pos += 1
                    continue

                pattern = locale_re if current is None else entry_re
                match = pattern.match(src, pos)
                if not match:
                    self.fail(f"Unparseable {name} near {src[pos:pos + 80]!r}")
                pos = match.end()
                if current is None:
                    locale, empty = match.groups()
                    self.assertNotIn(locale, locales, f"Duplicate locale .{locale} in {name}")
                    locales[locale] = {}
                    if not empty:
                        current = locale
                else:
                    key, value = match.groups()
                    self.assertNotIn(key, locales[current], f"Duplicate key {key!r} in {name} .{current}")
                    locales[current][key] = value

        owners: Dict[str, str] = {}
        for path in sorted(sources.glob("Localization*.swift")):
            src = path.read_text(encoding="utf-8")
            tables = list(marker.finditer(src))
            self.assertTrue(tables, f"No localization table in {path.name}")
            for table in tables:
                line = src.count("\n", 0, table.start()) + 1
                name = f"{path.name}:{line}"
                locales = parse_table(src, table.end(), name)
                self.assertEqual(set(locales), locale_names, f"Missing or unexpected locale in {name}")
                en_map = locales["en"]
                for key in en_map:
                    self.assertNotIn(key, owners, f"Duplicate key {key!r} in {name} and {owners.get(key)}")
                    owners[key] = name
                for locale in ("zhHans", "zhHant", "ja"):
                    translations = locales[locale]
                    self.assertEqual(set(translations), set(en_map), f"Key mismatch in {name} .{locale}")
                    for key, value in en_map.items():
                        self.assertEqual(
                            spec_re.findall(translations[key]),
                            spec_re.findall(value),
                            f"Format specifier mismatch for {key!r} in {name} .{locale}",
                        )

        self.assertGreater(len(owners), 100)
        loc_call_re = re.compile(rf'\bloc\(\s*{string}\s*\)')
        for path in sorted(sources.glob("*.swift")):
            if path.name.startswith("Localization"):
                continue
            for key in loc_call_re.findall(path.read_text(encoding="utf-8")):
                self.assertIn(key, owners, f"Missing localization key {key!r} referenced in {path.name}")

    def test_app_layer_uses_core_sources_no_split_brain(self) -> None:
        app_sources = "\n".join(
            p.read_text(encoding="utf-8")
            for p in sorted((REPO_ROOT / "Sources").glob("*.swift"))
            if not p.name.startswith("Core_")
        )
        required_core_calls = [
            "AGYLocator",
            "SessionLogic.parseLsofPresence",
            "SessionLogic.parseConversationMetadataJSON",
            "SessionLogic.parseSwarmMembersJSON",
            "SessionLogic.extractPresenceLockId",
            "SessionLogic.mergeConversationSummaryRows",
            "SessionLogic.parseSubagentRecordJSON",
            "TranscriptParse.parseAnnotationTitle",
            "NotchMachine.reduce",
            "NotchLiveWingMachine",
            "QuotaStateReducer.reduce",
            "QuotaPaceLogic",
            "RefreshQueueState",
            "MenuBarAnchorState",
            "MenuBarPanelMachine",
            "InstrumentMath",
            "TelemetryVisualMode",
            "UpdateCheckerMachine",
            "LiveTPSTracker",
            "ReplayStoreMachine",
            "ReplayPlaybackMachine",
            "HapticCadenceMachine",
            "AcousticEngineLifecycleMachine",
            "BlueprintWallpaperMachine",
            "SpecimenExporterMachine",
            # Deep Telemetry v2.2 Core machines & decoders (zero split-brain)
            "cacheThermal",
            "LiveWaitingToolGate",
            "ConversationDBStepDecoder",
            "SessionLogic.resolveLiveSessionDetail",
            "NotchLiveTelemetryWingResolver",
            "QuotaBurnProjector",
            "ActiveTopologyDriver",
            "AGYQuotaParser.extractUnifiedStateSyncAccessToken",
            "WorkspaceUsage",
            "ReplayPhaseAnatomy",
            "ReplayLogic.assembleSQLiteTrackData",
            # Zero-Python Native Scanner v3.0 Core contracts
            "NativeScannerLogic",
        ]
        native_io_src = NATIVE_SCANNER_IO_SWIFT.read_text(encoding="utf-8")
        is_native_scanner_stub = re.search(
            r"func\s+runCLIArguments\([^\n]*\)\s*->\s*Data\?\s*\{\s*nil\s*\}",
            native_io_src,
        ) is not None
        if not is_native_scanner_stub:
            required_core_calls.append("PricingRefreshMachine")
        for sym in required_core_calls:
            self.assertIn(sym, app_sources, msg=f"Split-brain check failed: {sym} not wired into app layer")
        monitor_core = (REPO_ROOT / "Sources" / "Core_MonitorState.swift").read_text(encoding="utf-8")
        detail = monitor_core.partition("func resolveLiveSessionDetail(")[2].partition("\n    }")[0]
        self.assertIn("resolveLiveSessionStatus(", detail)
        live_core = (REPO_ROOT / "Sources" / "Core_LiveTelemetry.swift").read_text(encoding="utf-8")
        self.assertIn("CacheThermalMachine.evaluate", live_core)
        native_core = NATIVE_SCANNER_CORE_SWIFT.read_text(encoding="utf-8")
        self.assertIn("enum PricingRefreshMachine", native_core)

    def test_opus_5_5_calibrated_fallback_and_scan_cache_v2(self) -> None:
        self.assertEqual(au.SCAN_CACHE_FORMAT_VERSION, 2)
        patterns = [pat for pat, _ in au.FALLBACK_FAMILY_PRICING]
        self.assertIn("claude-opus-5-5*", patterns)
        self.assertIn("claude-opus-*", patterns)
        self.assertLess(patterns.index("claude-opus-5-5*"), patterns.index("claude-opus-*"))

        opus55 = au.lookup_fallback_pricing("claude-opus-5-5-thinking")
        self.assertAlmostEqual(opus55["input"], 4.00)
        self.assertAlmostEqual(opus55["output"], 20.00)
        self.assertAlmostEqual(opus55["cache_write"], 5.00)
        self.assertAlmostEqual(opus55["cache_read"], 0.20)

        opus4 = au.lookup_fallback_pricing("claude-opus-4-6")
        self.assertAlmostEqual(opus4["input"], 5.00)
        self.assertAlmostEqual(opus4["output"], 25.00)


if __name__ == "__main__":
    unittest.main()
