"""Exercise the real HTTP endpoints with synthetic output instead of a Demucs model."""
import asyncio
import os
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch

import httpx

import demucs_server as server


class ServerTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        patcher = patch.multiple(server, WORK_ROOT=self.root, API_TOKEN="", MAX_UPLOAD_BYTES=20,
                                 MAX_STORAGE_BYTES=256, JOB_TTL_SECONDS=60)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.client = httpx.AsyncClient(transport=httpx.ASGITransport(app=server.app), base_url="http://test")
        self.addAsyncCleanup(self.client.aclose)

    def output(self, job, size=12):
        directory = job / "out" / server.DEMUCS_MODEL / "input"
        directory.mkdir(parents=True)
        for stem in server.ALLOWED_STEMS:
            (directory / f"{stem}.wav").write_bytes(b"s" * size)
        return directory

    async def upload(self, data=b"input"):
        return await self.client.post("/v1/separate", files={"file": ("test.wav", data, "audio/wav")})

    async def succeed(self, source, out_dir, request):
        self.assertEqual(source.read_bytes(), b"input")
        self.output(out_dir.parent)

    async def test_limits_before_processing_and_no_orphans(self):
        with patch.object(server, "run_demucs", new_callable=AsyncMock) as run:
            response = await self.upload(b"x" * 21)
            self.assertEqual(response.status_code, 413)
            self.assertEqual((await self.upload(b"")).status_code, 400)
            async def chunks():
                yield b"--test\r\n"
                yield b"x" * 70_000
            response = await self.client.post("/v1/separate", content=chunks(),
                                              headers={"Content-Type": "multipart/form-data; boundary=test"})
            self.assertEqual(response.status_code, 413)
            run.assert_not_awaited()
            self.assertFalse(list(self.root.iterdir()))

    async def test_success_deletes_input_and_authenticated_download_works(self):
        with patch.object(server, "API_TOKEN", "fixture"), patch.object(server, "run_demucs", self.succeed):
            self.assertEqual((await self.upload()).status_code, 401)
            self.client.headers["Authorization"] = "Bearer fixture"
            response = await self.upload()
            self.assertEqual(response.status_code, 200)
            body = response.json()
            self.assertEqual(set(body["stems"]), server.ALLOWED_STEMS)
            self.assertFalse((self.root / body["job_id"] / "input.wav").exists())
            for url in body["stems"].values():
                self.assertEqual((await self.client.get(url)).content, b"s" * 12)
            del self.client.headers["Authorization"]
            self.assertEqual((await self.client.get(url)).status_code, 401)

    async def test_failure_incomplete_and_cancelled_remove_current_job(self):
        for effect, code in [(None, 500), (OSError("failure"), 500), (asyncio.CancelledError(), None)]:
            with patch.object(server, "run_demucs", AsyncMock(side_effect=effect)), patch.object(server, "logger"):
                if code is None:
                    with self.assertRaises(asyncio.CancelledError):
                        await self.upload()
                else:
                    self.assertEqual((await self.upload()).status_code, code)
            self.assertFalse(list(self.root.iterdir()))

    async def test_ttl_and_capacity_preserve_active_jobs_downloads_and_unrelated_directories(self):
        now = time.time()
        jobs = [self.root / f"{i:032x}" for i in range(6)]
        for i, job in enumerate(jobs):
            self.output(job)
            stamp = now - 90 if i < 3 else now - (6 - i)
            os.utime(job, (stamp, stamp))
        unrelated = self.root / "unrelated"
        unrelated.mkdir()
        with server.hold_job(jobs[0]), server.hold_job(jobs[1]):
            self.assertTrue(server.cleanup_jobs(now=now))
            self.assertTrue(all(j.exists() for j in jobs[:2]))
            self.assertFalse(jobs[2].exists())
            with patch.object(server, "MAX_STORAGE_BYTES", 144):
                self.assertTrue(server.cleanup_jobs(now=now))
                self.assertFalse(jobs[3].exists() or jobs[4].exists())
                self.assertTrue(jobs[5].exists())
            with server.hold_job(jobs[0]):
                self.assertFalse(server.cleanup_jobs(now=now, reserve=200))
            server.cleanup_jobs(now=now)
            self.assertTrue(jobs[0].exists())
        server.cleanup_jobs(now=now)
        self.assertFalse(jobs[0].exists() or jobs[1].exists())
        self.assertTrue(unrelated.exists())

    async def test_response_protects_file_until_send_finishes_even_on_disconnect(self):
        job = self.root / ("a" * 32)
        self.output(job)
        response = await server.download_stem(job.name, "vocals")
        async def send(message):
            if message["type"] == "http.response.body":
                server.cleanup_jobs(now=time.time() + 120)
                self.assertTrue(job.exists())
                raise asyncio.CancelledError()
        with self.assertRaises(asyncio.CancelledError):
            await response({"type": "http", "asgi": {"spec_version": "2.4"}, "method": "GET", "headers": []}, AsyncMock(), send)
        server.cleanup_jobs(now=time.time() + 120)
        self.assertFalse(job.exists())

    async def test_over_budget_result_rejected_without_deleting_active_data(self):
        protected = self.root / ("a" * 32)
        self.output(protected, size=60)
        with server.hold_job(protected), patch.object(server, "run_demucs", self.succeed):
            response = await self.upload()
            self.assertEqual(response.status_code, 507)
            self.assertEqual(list(self.root.iterdir()), [protected])

    async def test_running_job_is_neither_evicted_nor_downloadable(self):
        started, resume = asyncio.Event(), asyncio.Event()

        async def worker(source, out_dir, request):
            self.output(out_dir.parent)
            started.set()
            await resume.wait()

        with patch.object(server, "run_demucs", worker):
            task = asyncio.create_task(self.upload())
            await asyncio.wait_for(started.wait(), 3)
            job = next(self.root.iterdir())
            server.cleanup_jobs(now=time.time() + 120)
            self.assertTrue(job.exists())
            self.assertEqual((await self.client.get(f"/v1/stems/{job.name}/vocals.wav")).status_code, 404)
            self.assertEqual((await self.upload()).status_code, 503)
            resume.set()
            self.assertEqual((await task).status_code, 200)

    async def test_startup_and_idle_cleanup(self):
        expired = self.root / ("a" * 32)
        self.output(expired)
        os.utime(expired, (1, 1))
        with patch.object(server, "JOB_TTL_SECONDS", 0.05):
            async with server.lifespan(server.app):
                self.assertFalse(expired.exists())
                self.output(expired)
                async with asyncio.timeout(2):
                    while expired.exists():
                        await asyncio.sleep(0.01)

    async def test_timeout_or_disconnect_reaps_worker(self):
        source = self.root / "input.wav"
        source.write_bytes(b"x")
        for disconnected, status in [(True, 499), (False, 504)]:
            proc = await asyncio.create_subprocess_exec(sys.executable, "-c", "import time; time.sleep(20)")
            try:
                with patch.object(server.asyncio, "create_subprocess_exec", AsyncMock(return_value=proc)), \
                        patch.object(server, "JOB_TIMEOUT_SECONDS", 0.1):
                    request = AsyncMock()
                    request.is_disconnected.return_value = disconnected
                    with self.assertRaises(server.HTTPException) as failure:
                        await server.run_demucs(source, self.root / "out", request)
                    self.assertEqual(failure.exception.status_code, status)
                    self.assertIsNotNone(proc.returncode)
            finally:
                if proc.returncode is None:
                    proc.kill()
                    await proc.wait()


if __name__ == "__main__":
    unittest.main()
