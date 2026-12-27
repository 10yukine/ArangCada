#!/usr/bin/env python3
"""Isolated, dependency-free PostgreSQL concurrency check for the guarded SOS RPC.

Run as a non-root Linux user with PostgreSQL binaries installed:
    python3 apps/admin_web/tool/check_sos_ack_race.py

No existing database is used. A temporary cluster with a private Unix socket
and no TCP listener is initialized and discarded. All records are synthetic.
Core functions are extracted verbatim from the repository's migrations.
The surrounding table/auth fixture is deliberately minimal.
"""

import os
from pathlib import Path
import queue
import re
import subprocess
import tempfile
import threading
import time
import unittest

ROOT = Path(__file__).resolve().parents[3]
MIGRATIONS = ROOT / "supabase" / "migrations"
PG_BIN = Path(os.environ.get("PG_BIN", "/usr/lib/postgresql/16/bin"))
ENV = {k: v for k, v in os.environ.items() if not k.startswith("PG")}
# Never inherit client load settings (including a host or password).
ENV.update({"LC_ALL": "C", "LANG": "C"})
ADMIN_A = "00000000-0000-0000-0000-000000000001"
ADMIN_B = "00000000-0000-0000-0000-000000000002"
TODA = "00000000-0000-0000-0000-000000000003"
COMMUTER = "00000000-0000-0000-0000-000000000004"
DISABLED = "00000000-0000-0000-0000-000000000005"
REPORT_A = "10000000-0000-0000-0000-000000000001"
REPORT_B = "10000000-0000-0000-0000-000000000002"
TIMEOUT = 10


def function_from(filename, name):
    sql = (MIGRATIONS / filename).read_text()
    # Bodies contain semicolons, so capture from the header through its
    # terminating dollar quote (rather than splitting statements).
    pattern = rf"create (?:or replace )?function public\.{name}\([\s\S]*?\n\$\$;"
    matches = re.findall(pattern, sql, re.IGNORECASE)
    if len(matches) != 1:
        raise RuntimeError(f"Expected one exact definition for {name}")
    return matches[0]


def checked(args, **kwargs):
    return subprocess.run(
        [str(arg) for arg in args], env=ENV, text=True,
        check=True, capture_output=True, timeout=30, **kwargs,
    )


class Client:
    """A persistent psql connection, with bounded wait for each response."""

    def __init__(self, cluster, label, actor):
        self.proc = subprocess.Popen(
            cluster.psql(), env={**ENV, "PGAPPNAME": label},
            text=True, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT, bufsize=1,
        )
        self.output = queue.Queue()
        self.serial = 0
        self.pending = None

        def read():
            for line in self.proc.stdout:
                self.output.put(line.rstrip("\n"))
            self.output.put(None)

        self.reader = threading.Thread(target=read, daemon=True)
        self.reader.start()
        self.run(
            f"SET ROLE authenticated;"
            f"SET request.jwt.claim.sub = '{actor}';"
            "SET statement_timeout = '8s';"
        )

    def send(self, statement):
        if self.pending is not None:
            raise RuntimeError("A statement is already executing")
        self.serial += 1
        self.pending = f"__done_{self.serial}__"
        self.proc.stdin.write(f"{statement}\n\\echo {self.pending}\n")
        self.proc.stdin.flush()

    def receive(self):
        deadline = time.monotonic() + TIMEOUT
        lines = []
        while True:
            line = self.output.get(timeout=max(0.01, deadline - time.monotonic()))
            if line is None:
                raise RuntimeError(f"psql closed before completion: {lines}")
            if line == self.pending:
                self.pending = None
                return lines
            lines.append(line)

    def run(self, statement):
        self.send(statement)
        output = self.receive()
        if any(line.startswith("ERROR:") for line in output):
            raise RuntimeError(f"Query failed: {output}")
        return output

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=TIMEOUT)
        except subprocess.TimeoutExpired:
            self.proc.kill()
            self.proc.wait()
        self.reader.join(timeout=TIMEOUT)
        self.proc.stdout.close()


class Cluster:
    def __init__(self, directory):
        self.socket = directory / "socket"
        self.socket.mkdir(mode=0o700)
        self.data = directory / "data"
        self.log = directory / "server.log"
        checked([PG_BIN / "initdb", "-D", self.data, "-A", "trust",
                 "--no-locale", "-U", "harness_owner"])
        checked([PG_BIN / "pg_ctl", "-D", self.data, "-l", self.log,
                 "-o", f"-h '' -k {self.socket} -p 5432 -F", "-w", "start"])

    def psql(self):
        return [
            str(PG_BIN / "psql"), "-X", "-qAt", "-h", str(self.socket),
            "-p", "5432", "-U", "harness_owner", "-d", "postgres",
        ]

    def sql(self, statement):
        return checked([*self.psql(), "-v", "ON_ERROR_STOP=1", "-c", statement]).stdout.strip()

    def wait_for_lock(self, label):
        deadline = time.monotonic() + 4
        while time.monotonic() < deadline:
            # Observe an actual server lock wait, not a timing-only guess.
            result = self.sql(
                "SELECT count(*) FROM pg_stat_activity "
                f"WHERE application_name='{label}' "
                "AND state='active' AND wait_event_type='Lock'"
            )
            if result == "1":
                return
            time.sleep(0.025)
        raise AssertionError(f"{label} never entered a PostgreSQL lock wait")

    def stop(self):
        checked([PG_BIN / "pg_ctl", "-D", self.data, "-m", "immediate", "-w", "stop"])


def schema():
    # Minimal tables containing the columns the three actual functions use.
    fixture = """
CREATE ROLE authenticated;
CREATE ROLE anon;
CREATE SCHEMA auth;
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT current_setting('request.jwt.claim.sub', true)::uuid;
$$;
CREATE TABLE public.profiles (id uuid PRIMARY KEY, role text NOT NULL,
  status text NOT NULL);
CREATE TABLE public.admin_scopes (admin_id uuid PRIMARY KEY, scope text NOT NULL);
CREATE TABLE public.sos_reports (
  id uuid PRIMARY KEY, reporter_id uuid NOT NULL, trip_id uuid,
  status text NOT NULL DEFAULT 'new'
    CHECK (status IN ('new', 'acknowledged', 'investigating', 'escalated',
                     'resolved', 'dismissed')),
  admin_note text, updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE public.admin_audit_logs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_id uuid NOT NULL,
  action text NOT NULL,
  target_profile_id uuid,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at timestamptz NOT NULL DEFAULT now());
"""
    is_admin = function_from(
        "20260825133421_live_connected_vertical_slice.sql", "is_admin")
    update = function_from(
        "20260825170000_live_connected_remote_reconciliation.sql",
        "update_sos_status")
    acknowledge = function_from(
        "20261226160000_account_rules_review.sql", "acknowledge_new_sos")
    permissions = """
REVOKE ALL ON FUNCTION public.acknowledge_new_sos(uuid) FROM public, anon;
GRANT EXECUTE ON FUNCTION public.acknowledge_new_sos(uuid) TO authenticated;
REVOKE EXECUTE ON FUNCTION public.update_sos_status(uuid, text, text)
    FROM public, anon;
GRANT EXECUTE ON FUNCTION public.update_sos_status(uuid, text, text)
    TO authenticated;
"""
    return "\n".join([fixture, is_admin, update, acknowledge, permissions])


def ack(report=REPORT_A):
    return f"SELECT public.acknowledge_new_sos('{report}');"


class SosRaceTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        if os.geteuid() == 0:
            raise RuntimeError("Run as a non-root user")
        for binary in ("initdb", "pg_ctl", "psql"):
            if not (PG_BIN / binary).is_file():
                raise RuntimeError(f"PostgreSQL binary missing: {PG_BIN / binary}")
        temp = tempfile.TemporaryDirectory(prefix="sos-race-", dir="/tmp")
        cls.addClassCleanup(temp.cleanup)
        cls.cluster = Cluster(Path(temp.name))
        cls.addClassCleanup(cls.cluster.stop)
        cls.cluster.sql(schema())

    def setUp(self):
        self.cluster.sql(f"""
TRUNCATE public.sos_reports, public.admin_audit_logs, public.profiles,
  public.admin_scopes;
INSERT INTO public.profiles (id, role, status) VALUES
  ('{ADMIN_A}', 'admin', 'active'),
  ('{ADMIN_B}', 'admin', 'active'),
  ('{TODA}', 'admin', 'active'),
  ('{COMMUTER}', 'rider', 'active'),
  ('{DISABLED}', 'admin', 'suspended');
INSERT INTO public.admin_scopes VALUES ('{TODA}', 'toda');
INSERT INTO public.sos_reports (id, reporter_id) VALUES
  ('{REPORT_A}', '{COMMUTER}'), ('{REPORT_B}', '{COMMUTER}');
""")

    def client(self, name, actor):
        client = Client(self.cluster, name, actor)
        self.addCleanup(client.close)
        return client

    def audit(self, report=REPORT_A):
        return self.cluster.sql(
            "SELECT actor_id || '|' || count(*) "
            "FROM public.admin_audit_logs "
            "WHERE action='safety.acknowledged' "
            f"AND metadata->>'report_id'='{report}' GROUP BY actor_id"
        )

    def status(self, report=REPORT_A):
        return self.cluster.sql(f"SELECT status FROM public.sos_reports WHERE id='{report}'")

    def assert_winner(self, actor, report=REPORT_A):
        self.assertEqual(self.status(report), "acknowledged")
        self.assertEqual(self.audit(report), f"{actor}|1")
        self.assertEqual(self.cluster.sql(
            "SELECT count(*) FROM public.admin_audit_logs l "
            "JOIN public.sos_reports r ON r.id = (l.metadata->>'report_id')::uuid "
            f"WHERE r.id='{report}' AND l.action='safety.acknowledged' "
            "AND l.created_at=r.updated_at"
        ), "1")

    def same_incident(self, first_actor, second_actor, rollback=False):
        first = self.client("first", first_actor)
        second = self.client("second", second_actor)
        self.assertEqual(first.run("BEGIN; " + ack()), ["t"])
        second.send(ack())
        self.cluster.wait_for_lock("second")
        first.run("ROLLBACK;" if rollback else "COMMIT;")
        self.assertEqual(second.receive(), ["t" if rollback else "f"])
        self.assert_winner(second_actor if rollback else first_actor)

    def test_a_wins_simultaneous_first_ack(self):
        self.same_incident(ADMIN_A, ADMIN_B)

    def test_b_wins_simultaneous_first_ack(self):
        self.same_incident(ADMIN_B, ADMIN_A)

    def test_two_concurrent_clicks_by_same_administrator(self):
        self.same_incident(ADMIN_A, ADMIN_A)

    def test_rollback_allows_waiting_ack(self):
        self.same_incident(ADMIN_A, ADMIN_B, rollback=True)

    def test_two_different_incidents_do_not_block(self):
        first = self.client("first", ADMIN_A)
        second = self.client("second", ADMIN_B)
        self.assertEqual(first.run("BEGIN; " + ack()), ["t"])
        # Second transaction must complete before first commits.
        self.assertEqual(second.run(ack(REPORT_B)), ["t"])
        self.assert_winner(ADMIN_B, REPORT_B)
        first.run("COMMIT;")
        self.assert_winner(ADMIN_A, REPORT_A)

    def test_retry_after_committed_reply_discarded_and_double_click(self):
        first = self.client("first", ADMIN_A)
        # Commit, deliberately ignore the response as though the client lost it.
        first.run(ack())
        retry = self.client("retry", ADMIN_A)
        self.assertEqual(retry.run(ack() + ack()), ["f", "f"])
        self.assert_winner(ADMIN_A)

    def test_delayed_ack_does_not_overwrite_advanced_status(self):
        first = self.client("first", ADMIN_A)
        second = self.client("second", ADMIN_B)
        self.assertEqual(first.run(ack()), ["t"])
        self.assertEqual(second.run(
            f"SELECT (public.update_sos_status('{REPORT_A}', "
            "'investigating', 'synthetic investigation')).status;"
        ), ["investigating"])
        self.assertEqual(first.run(ack()), ["f"])
        self.assertEqual(self.status(), "investigating")
        self.assertEqual(self.audit(), f"{ADMIN_A}|1")

    def test_ack_waiting_for_advanced_status_does_not_reopen_incident(self):
        first = self.client("first", ADMIN_A)
        second = self.client("second", ADMIN_B)
        self.assertEqual(first.run(
            f"BEGIN; SELECT (public.update_sos_status('{REPORT_A}', "
            "'escalated', 'synthetic escalation')).status;"
        ), ["escalated"])
        second.send(ack())
        self.cluster.wait_for_lock("second")
        first.run("COMMIT;")
        self.assertEqual(second.receive(), ["f"])
        self.assertEqual(self.status(), "escalated")
        self.assertEqual(self.audit(), "")

    def test_only_active_lgu_can_ack(self):
        for name, actor in (("toda", TODA), ("commuter", COMMUTER),
                            ("disabled", DISABLED)):
            with self.subTest(role=name):
                client = self.client(name, actor)
                client.send("\\set VERBOSITY verbose\n" + ack())
                output = client.receive()
                self.assertTrue(any("42501" in line for line in output), output)
        self.assertEqual(self.status(), "new")
        self.assertEqual(self.audit(), "")


if __name__ == "__main__":
    unittest.main(verbosity=2)
