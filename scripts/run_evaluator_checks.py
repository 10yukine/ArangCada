"""Focused evaluator regression plan; no action until explicitly run.

Mock-only Flutter suites, with locked offline dependencies. No Docker, DB,
deployment, signing, device access or real API keys. This is not a full release
test and cannot establish phone or server behavior.
"""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
FLUTTER_VERSION = "3.44.9"
MOCK_DEFINES = tuple(
    f"--dart-define={name}=ci"
    for name in (
        "ORS_API_KEY",
        "GOOGLE_ROUTES_API_KEY",
        "GOOGLE_PLACES_API_KEY",
        "GOOGLE_MAPS_API_KEY",
        "MAPTILER_KEY",
    )
)
SUITES = {
    "mobile": (
        "test/app/session_restoration_test.dart",
        "test/app/update_waits_for_trip_test.dart",
        "test/app/tablet_screen_sweep_test.dart",
        "test/app/dark_theme_test.dart",
        "test/core/widgets/rated_avatar_test.dart",
        "test/core/widgets/sos_hold_button_test.dart",
        "test/data/account_scope_test.dart",
        "test/data/remote/account_rules_repository_test.dart",
        "test/data/remote/driver_availability_lifecycle_test.dart",
        "test/data/remote/driver_documents_repository_test.dart",
        "test/data/remote/ride_time_client_test.dart",
        "test/data/remote/sos_report_test.dart",
        "test/data/remote/trip_stream_replay_test.dart",
        "test/data/repositories/sign_in_attempts_test.dart",
        "test/features/auth/login_attempts_test.dart",
        "test/features/driver/driver_earnings_screen_test.dart",
        "test/features/driver/driver_home_offer_expiry_test.dart",
        "test/features/profile/app_settings_screen_test.dart",
        "test/features/profile/delete_account_screen_test.dart",
        "test/features/profile/driver_documents_screen_test.dart",
        "test/features/profile/reports_and_blocks_screen_test.dart",
        "test/features/trip/active_trip_sos_test.dart",
    ),
    "admin_web": (
        "test/account_rules_test.dart",
        "test/admin_live_updates_test.dart",
        "test/archive_and_audit_test.dart",
        "test/document_file_test.dart",
        "test/document_picker_escape_test.dart",
        "test/driver_document_review_test.dart",
        "test/layout_sweep_test.dart",
        "test/map_interaction_test.dart",
        "test/sos_acknowledgment_test.dart",
        "test/sos_alert_test.dart",
    ),
}


def plan(app: str, flutter: str = "flutter") -> list[list[str]]:
    return [
        [flutter, "pub", "get", "--offline", "--enforce-lockfile"],
        [flutter, "analyze", "--no-pub"],
        [
            flutter, "test", "--no-pub", "--concurrency=1",
            "--reporter=expanded", *MOCK_DEFINES, *SUITES[app],
        ],
    ]


def verify_paths(apps: list[str]) -> None:
    for app in apps:
        cwd = ROOT / "apps" / app
        for name in ("pubspec.yaml", "pubspec.lock", *SUITES[app]):
            if not (cwd / name).is_file():
                raise FileNotFoundError(f"Missing expected source: apps/{app}/{name}")


def test_env() -> dict[str, str]:
    # The suites use compile-time synthetic defines, not environment credentials.
    # Also remove service-specific inherited variables as defense in depth.
    prefixes = (
        "SUPABASE", "POSTGRES", "PGPASSWORD", "PGHOST", "DATABASE_URL",
        "GOOGLE_MAPS", "GOOGLE_PLACES", "GOOGLE_ROUTES", "FIREBASE",
        "MAPTILER", "ORS_API", "LOCATIONIQ", "RESEND", "SEMAPHORE", "FCM",
    )
    env = {k: v for k, v in os.environ.items()
           if not k.upper().startswith(prefixes)}
    env["CI"] = "true"
    env["FLUTTER_SUPPRESS_ANALYTICS"] = "true"
    return env


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", choices=("all", *SUITES), default="all")
    parser.add_argument("--run", action="store_true",
                        help="Actually run offline locked focused suites")
    args = parser.parse_args()
    apps = list(SUITES) if args.app == "all" else [args.app]
    try:
        verify_paths(apps)
        if not args.run:
            for app in apps:
                print(f"apps/{app} ({len(SUITES[app])} focused files)")
                for command in plan(app):
                    print("  " + " ".join(command))
            print("DRY RUN: no Flutter command executed.")
            return 0

        flutter = shutil.which("flutter")
        if not flutter:
            raise RuntimeError(f"Flutter {FLUTTER_VERSION} is required; install nothing automatically.")
        env = test_env()
        version = subprocess.run(
            [flutter, "--version", "--machine"], cwd=ROOT,
            env=env, check=True, capture_output=True, text=True,
        )
        actual = json.loads(version.stdout).get("frameworkVersion")
        if actual != FLUTTER_VERSION:
            raise RuntimeError(f"Expected Flutter {FLUTTER_VERSION}; found {actual}.")
        for app in apps:
            cwd = ROOT / "apps" / app
            original_lock = (cwd / "pubspec.lock").read_bytes()
            for command in plan(app, flutter):
                print(f"apps/{app}: {command[1]} {command[2] if len(command)>2 else ''}", flush=True)
                subprocess.run(command, cwd=cwd, env=env, check=True)
                if (cwd / "pubspec.lock").read_bytes() != original_lock:
                    raise RuntimeError(f"Unexpected lockfile change in apps/{app}; inspect before continuing.")
        print("Focused suites completed successfully; phone/backend checks remain separate.")
        return 0
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as exc:
        print(f"Evaluator checks stopped: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
