import asyncio
import json
import os
import socket
import sqlite3
import ssl
import struct
import subprocess
import sys
import tempfile
import time
import unittest
import zipfile
from contextlib import closing
from pathlib import Path

import httpx2
from mcp import ClientSession
from mcp.client.streamable_http import streamable_http_client

from fx_analyzer_mcp.deployment import backup, bundle, configure, export_state, import_state
from fx_analyzer_mcp.deltas import EventStore
from fx_analyzer_mcp.lan import load_network
from test_deltas import example


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)

    def test_configuration_is_portable_and_never_overwrites(self):
        config = configure(self.root / "runtime", self.root / "bridge", "10.0.0.42", "GOLD#")
        network = load_network(config)
        self.assertEqual(network.host, "10.0.0.42")
        self.assertTrue(network.token_file.is_file())
        self.assertNotIn(str(self.root), config.read_text().split("v2_db = ")[1].splitlines()[0])
        with self.assertRaises(FileExistsError):
            configure(self.root / "runtime", self.root / "bridge", "10.0.0.42", "GOLD#")
        with self.assertRaises(ValueError):
            configure(self.root / "bad", self.root / "bridge", "0.0.0.0", "GOLD#")

    def test_sqlite_backup_includes_live_transaction_and_refuses_overwrite(self):
        source, destination = self.root / "source.db", self.root / "backup.db"
        with closing(sqlite3.connect(source)) as conn, conn:
            conn.execute("CREATE TABLE records(value TEXT)")
            conn.execute("INSERT INTO records VALUES('保存済み')")
            conn.commit()
            backup(source, destination)
        with closing(sqlite3.connect(destination)) as conn:
            self.assertEqual(conn.execute("SELECT value FROM records").fetchone()[0], "保存済み")
        with self.assertRaises(FileExistsError):
            backup(source, destination)

    def test_migration_keeps_counter_and_outbox_without_credentials(self):
        old = configure(self.root / "old", self.root / "old-bridge", "127.0.0.1", "USDJPY")
        EventStore(self.root / "old/data/fx-analyzer-v2.sqlite3").apply(example())
        chart = self.root / "old-bridge/test-mt4/chart-1"
        (chart / "outbox").mkdir(parents=True)
        (chart / "sequence.bin").write_bytes(struct.pack("<q", 1))
        (chart / "outbox/00000000000000000001.json").write_text(json.dumps(example()), encoding="utf-8")
        archive = self.root / "migration.zip"
        export_state(old, archive)
        with zipfile.ZipFile(archive) as content:
            self.assertFalse(any("secret" in name or "token" in name for name in content.namelist()))
        new = configure(self.root / "new", self.root / "new-bridge", "127.0.0.1", "USDJPY")
        self.assertEqual(import_state(new, archive), 3)
        self.assertEqual((self.root / "new-bridge/test-mt4/chart-1/sequence.bin").read_bytes(), struct.pack("<q", 1))
        store = EventStore(self.root / "new/data/fx-analyzer-v2.sqlite3")
        self.assertEqual(store.context("test-mt4", "chart-1", "USDJPY")["status"], "ok")
        with self.assertRaises(FileExistsError):
            import_state(new, archive)

    def test_distribution_excludes_private_data(self):
        project = Path(__file__).resolve().parents[2]
        output = self.root / "portable.zip"
        self.assertGreater(bundle(project, output), 10)
        with zipfile.ZipFile(output) as archive:
            names = archive.namelist()
            self.assertIn("mcp-server/windows/Setup.ps1", names)
            self.assertFalse(any("config.local" in n or n.endswith(".sqlite3") or "venv" in n or "local-operation" in n for n in names))


class HttpsMcpTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        root = Path(cls.temp.name)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            cls.port = sock.getsockname()[1]
        cls.config = configure(root / "runtime", root / "bridge", "127.0.0.1", "USDJPY", port=cls.port)
        EventStore(root / "runtime/data/fx-analyzer-v2.sqlite3").apply(example())
        cls.token = (root / "runtime/secrets/mcp-token.txt").read_text().strip()
        cls.ssl_context = ssl.create_default_context(cafile=str(root / "runtime/ca.pem"))
        cls.url = f"https://127.0.0.1:{cls.port}/mcp"
        cls.log = (root / "server.log").open("wb")
        cls.process = subprocess.Popen([sys.executable, "-m", "fx_analyzer_mcp.lan", "--config", str(cls.config)],
            stdout=cls.log, stderr=cls.log,
            creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0)
        cls.client = httpx2.Client(verify=cls.ssl_context, trust_env=False, timeout=3)
        for _ in range(100):
            try:
                if cls.client.get(cls.url).status_code == 401:
                    return
            except httpx2.HTTPError:
                pass
            if cls.process.poll() is not None:
                break
            time.sleep(.05)
        cls.tearDownClass()
        raise RuntimeError("TLS MCP server failed to start")

    @classmethod
    def tearDownClass(cls):
        cls.client.close()
        cls.process.terminate()
        cls.process.wait(timeout=10)
        cls.log.close()
        cls.temp.cleanup()

    def test_tls_auth_and_host_validation(self):
        self.assertEqual(self.client.get(self.url).status_code, 401)
        self.assertEqual(self.client.get(self.url, headers={"Authorization": "Bearer wrong"}).status_code, 401)
        response = self.client.post(self.url, headers={"Authorization": "Bearer " + self.token, "Host": "unexpected.invalid"}, json={})
        self.assertEqual(response.status_code, 421)

    def test_real_https_mcp_handshake_and_tool_call(self):
        async def check():
            async with httpx2.AsyncClient(verify=self.ssl_context, headers={"Authorization": "Bearer " + self.token}, trust_env=False) as http:
                async with streamable_http_client(self.url, http_client=http) as (read, write):
                    async with ClientSession(read, write) as session:
                        await session.initialize()
                        tools = await session.list_tools()
                        self.assertIn("get_market_context", {t.name for t in tools.tools})
                        result = await session.call_tool("get_market_context", {"source_id": "test-mt4", "chart_id": "chart-1", "symbol": "USDJPY"})
                        self.assertFalse(result.is_error)
                        data = result.structured_content or json.loads(result.content[0].text)
                        self.assertEqual(len(data["bars"]), 6)
        asyncio.run(check())


if __name__ == "__main__":
    unittest.main()
