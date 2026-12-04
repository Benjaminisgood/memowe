import io
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from tempfile import TemporaryDirectory
from threading import Thread
from unittest.mock import Mock
from uuid import UUID, uuid4

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import RequestFactory, TestCase, override_settings
from django.utils import timezone
from PIL import Image
from pypdf import PdfWriter

from . import services, views
from .comfy import ComfyUI, reference_sheet
from .models import ArtTask, Asset
from .storage import prepare, storage
from .worker import MAX_FAILURES, claim, process_one, publish


def picture():
    output = io.BytesIO()
    image = Image.new("RGB", (24, 18), "orange")
    meta = Image.Exif()
    meta[270] = "private camera location"
    image.save(output, "JPEG", exif=meta)
    return output.getvalue()


def model_png(first, second=None):
    image = Image.new("RGBA", (128, 96), first)
    if second:
        image.paste(second, (64, 0, 128, 96))
    output = io.BytesIO()
    image.save(output, "PNG")
    return output.getvalue()


class ArtMediaTests(TestCase):
    def setUp(self):
        self.dir = TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        overrides = override_settings(MEMOWE_PRIVATE_ROOT=self.dir.name)
        overrides.enable()
        self.addCleanup(overrides.disable)
        self.requests = RequestFactory()
        self.space = uuid4()
        self.a, self.b = uuid4(), uuid4()

    def upload(self, data, kind="photo", name="合影.jpg", asset_id=None, author=None):
        form = {"kind": kind, "file": SimpleUploadedFile(name, data)}
        if asset_id:
            form["id"] = str(asset_id)
        return views.upload(self.requests.post("/api/assets", form), self.space, author or self.a)

    def test_private_images_and_idempotent_identity(self):
        data, local_id = picture(), uuid4()
        self.assertEqual(self.upload(data, asset_id=local_id).status_code, 201)
        self.assertEqual(self.upload(data, asset_id=local_id).status_code, 200)
        self.assertEqual(self.upload(data, asset_id=local_id, author=self.b).status_code, 409)
        self.assertEqual(self.upload(data + b"changed", asset_id=local_id).status_code, 409)
        self.assertTrue(services.owns_asset(self.space, local_id, self.a))
        self.assertFalse(services.owns_asset(self.space, local_id, self.b))
        self.assertFalse(services.owns_asset(self.space, "invalid"))
        get = self.requests.get("/api/assets")
        self.assertEqual(views.download(get, uuid4(), local_id).status_code, 404)
        ok = views.download(get, self.space, local_id)
        self.assertEqual(ok["Cache-Control"], "private, no-store")
        self.assertEqual(ok["Content-Type"], "image/jpeg")
        self.assertEqual(Image.open(io.BytesIO(b"".join(ok.streaming_content))).getexif(), {})
        ok.file_to_stream.close()
        self.assertEqual(Asset.objects.count(), 1)

    def test_scene_reference_places_both_portraits_on_a_continuous_background(self):
        from types import SimpleNamespace
        from django.core.files.base import ContentFile

        red, blue = (193, 40, 45), (40, 75, 176)
        portraits = []
        for name, color in [("first", red), ("second", blue)]:
            path = storage().save(name + ".png", ContentFile(model_png(color)))
            portraits.append(SimpleNamespace(file_name=path))
        with Image.open(io.BytesIO(reference_sheet(portraits))) as sheet:
            self.assertEqual(sheet.size, (1024, 768))
            self.assertEqual(sheet.getpixel((310, 330)), red)
            self.assertEqual(sheet.getpixel((725, 390)), blue)
            # The old two-column paste had white letterboxing and a hard center seam.
            self.assertNotEqual(sheet.getpixel((40, 8)), sheet.getpixel((40, 754)))
            for y in (12, 280, 750):
                left, right = sheet.getpixel((510, y)), sheet.getpixel((514, y))
                self.assertLess(max(abs(a - b) for a, b in zip(left, right)), 16)

    def test_pdf_round_trip_and_file_type_validation(self):
        pdf = io.BytesIO()
        writer = PdfWriter()
        writer.add_blank_page(80, 80)
        writer.write(pdf)
        response = self.upload(pdf.getvalue(), "ticket", "发票.pdf")
        asset_id = json.loads(response.content)["id"]
        ok = views.download(self.requests.get("/"), self.space, asset_id)
        self.assertTrue(ok["Content-Disposition"].startswith("attachment"))
        self.assertEqual(ok["Content-Type"], "application/pdf")
        self.assertEqual(b"".join(ok.streaming_content), pdf.getvalue())
        ok.file_to_stream.close()
        self.assertEqual(self.upload(b"<svg/>", "photo").status_code, 400)
        self.assertEqual(self.upload(b"%PDF-invalid", "ticket").status_code, 400)
        self.assertEqual(self.upload(pdf.getvalue(), "photo").status_code, 400)

    def test_revoked_or_replaced_job_cannot_publish_old_image(self):
        scene = services.enqueue_creation(self.space, uuid4(), "面馆 X 的发票 100 元")
        old = claim()
        self.assertEqual(old.topic, "dining")
        self.assertIsNone(claim())
        services.invalidate(self.space, "scene", scene.subject_id)
        publish(old, prepare(picture(), "art"))
        self.assertEqual(services.list_art(self.space), [])
        self.assertFalse(Asset.objects.exists())
        first = services.enqueue_creation(self.space, scene.subject_id, "公园")
        self.assertEqual(first.revision, old.revision + 2)
        self.assertEqual(first.topic, "park")
        self.assertFalse(process_one(None))

    def test_blank_model_output_retries_to_limit_and_does_not_publish(self):
        samples = [
            model_png("black"), model_png("orange"), model_png((0, 1, 2, 255), (3, 4, 4, 255)),
            model_png((255, 60, 0, 0), (0, 155, 95, 0)),
        ]
        task = services.enqueue_npc(self.space, uuid4())
        provider = Mock()
        provider.submit.return_value = "model-queue-id"
        provider.fetch.side_effect = samples
        self.assertEqual(len(samples), MAX_FAILURES)
        for attempt in range(1, MAX_FAILURES + 1):
            for _ in range(2):  # Submit, then fetch the completed image.
                ArtTask.objects.filter(pk=task.pk).update(available_at=timezone.now())
                self.assertTrue(process_one(provider))
            task.refresh_from_db()
            self.assertEqual(task.attempts, attempt)
            self.assertEqual(task.status, "queued" if attempt < MAX_FAILURES else "failed")
            self.assertEqual(task.error_code, "blank_model_output")
            self.assertEqual(task.remote_id, "")
            self.assertFalse(task.result_id)
            self.assertFalse(Asset.objects.exists())
        self.assertFalse(process_one(provider))
        self.assertEqual(services.list_art(self.space)[0]["error_code"], "blank_model_output")
        for kind in ("photo", "ticket"):
            self.assertEqual(self.upload(samples[0], kind, "black.png").status_code, 201)

    def test_valid_alpha_only_silhouette_after_blank_attempt_can_publish(self):
        task = services.enqueue_npc(self.space, uuid4())
        provider = Mock()
        provider.submit.return_value = "job"
        # A white shape on a transparent background is visible and can be used as a sticker.
        provider.fetch.side_effect = [model_png("white"), model_png((255,255,255,0), "white")]
        for _ in range(4):
            ArtTask.objects.filter(pk=task.pk).update(available_at=timezone.now())
            self.assertTrue(process_one(provider))
        task.refresh_from_db()
        self.assertEqual(task.status, "ready")
        self.assertEqual(task.error_code, "")
        self.assertTrue(task.result_id)
        self.assertEqual(Asset.objects.filter(source="generated").count(), 1)

    def test_generation_workflow_with_local_http_protocol_double(self):
        # Exercises the real adapter and graph submission, without models, API keys or any paid requests.
        submissions, uploads = [], []
        image_bytes = model_png("darkslateblue", "orange")

        class Endpoint(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def reply(self, data, image=False):
                self.send_response(200)
                self.send_header("Content-Type", "image/png" if image else "application/json")
                self.end_headers()
                self.wfile.write(data if image else json.dumps(data).encode())

            def do_POST(self):
                body = self.rfile.read(int(self.headers["Content-Length"]))
                if self.path == "/upload/image":
                    uploads.append(body)
                    self.reply({"name": "cast.png", "subfolder": "memowe"})
                elif self.path == "/prompt":
                    submissions.append(json.loads(body)["prompt"])
                    self.reply({"prompt_id": str(len(submissions))})
                else:
                    self.send_error(404)

            def do_GET(self):
                if self.path.startswith("/history/"):
                    job = self.path.split("/")[-1]
                    self.reply({job: {"status": {"completed": True}, "outputs": {"7": {"images": [
                        {"filename": "result.png", "subfolder": "", "type": "output"}]}}}})
                elif self.path.startswith("/view?"):
                    self.reply(image_bytes, image=True)
                else:
                    self.send_error(404)

        http = ThreadingHTTPServer(("127.0.0.1", 0), Endpoint)
        Thread(target=http.serve_forever, daemon=True).start()
        self.addCleanup(http.server_close)
        self.addCleanup(http.shutdown)
        provider = ComfyUI(f"http://127.0.0.1:{http.server_port}", "local-model.safetensors")
        def drain():
            for _ in range(20):
                if not ArtTask.objects.exclude(status="ready").filter(active=True).exists():
                    return
                ArtTask.objects.filter(active=True).update(available_at=timezone.now())
                process_one(provider)
            self.fail("Queue did not reach ready")
        services.enqueue_pair(self.space, (self.a, self.b))
        drain()
        portraits = [row["asset_id"] for row in services.list_art(self.space)]
        activity = uuid4()
        services.enqueue_creation(self.space, activity, "公园 私密地址")
        drain()
        self.assertEqual(len(submissions), 3)
        self.assertEqual(len(uploads), 1)
        self.assertIn(b"image/png", uploads[0])
        for portrait in submissions[:2]:
            prompt = portrait["2"]["inputs"]["text"].lower()
            composition = prompt.split(".")[0]
            self.assertIn("fictional adult", composition)
            self.assertIn("eyes, nose and mouth", composition)
            self.assertIn("head-and-shoulders", prompt)
            self.assertIn("background", prompt)
            self.assertIn("silhouette", portrait["3"]["inputs"]["text"])
            self.assertNotIn("planet", prompt)
            self.assertNotIn("#", prompt)
            self.assertIn("group portrait", portrait["3"]["inputs"]["text"])
            self.assertEqual(portrait["4"]["inputs"], {"width": 512, "height": 512, "batch_size": 1})
        self.assertEqual(submissions[0]["2"], submissions[1]["2"])
        self.assertNotEqual(submissions[0]["5"]["inputs"]["seed"], submissions[1]["5"]["inputs"]["seed"])
        graph = submissions[-1]
        self.assertEqual(graph["8"]["inputs"]["image"], "memowe/cast.png")
        self.assertIn("Two distinct fictional adults from the reference, walking side by side through park gardens",
                      graph["2"]["inputs"]["text"])
        self.assertNotIn("group portrait", graph["3"]["inputs"]["text"])
        self.assertNotIn("私密地址", str(graph))
        self.assertEqual(graph["1"]["inputs"]["ckpt_name"], "local-model.safetensors")
        art = services.list_art(self.space)
        scene = next(x for x in art if x["kind"] == "scene")
        self.assertEqual(scene["status"], "ready")
        original_scene = Asset.objects.get(pk=UUID(scene["asset_id"]))
        services.enqueue_creation(self.space, activity, "公园")
        self.assertFalse(process_one(provider))
        self.assertEqual(services.list_art(self.space), art)
        self.assertTrue(all(i is not None for i in portraits))
        with self.captureOnCommitCallbacks(execute=True):
            services.invalidate(self.space, "scene", activity)
        self.assertFalse(storage().exists(original_scene.file_name))
        self.assertFalse(Asset.objects.filter(pk=original_scene.pk).exists())
        services.revoke_workspace(self.space)
        self.assertEqual(services.list_art(self.space), [])


class PrivateMediaApiTests(TestCase):
    def setUp(self):
        self.dir = TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        overrides = override_settings(MEMOWE_PRIVATE_ROOT=self.dir.name)
        overrides.enable()
        self.addCleanup(overrides.disable)
        a = self.client.post("/api/spaces", {"name": "A"}, content_type="application/json").json()
        b = self.client.post("/api/join", {"name": "B", "invite": a["invite"]}, content_type="application/json").json()
        self.a = {"Authorization": "Bearer " + a["token"]}
        self.b = {"Authorization": "Bearer " + b["token"]}

    def raw(self, asset, headers):
        response = self.client.get("/api/assets/" + str(asset), headers=headers)
        self.assertEqual(response.status_code, 200)
        return b"".join(response.streaming_content)

    def test_selected_pdf_receipt_masks_flatten_and_original_remains_private(self):
        import pypdfium2 as pdfium
        from pypdf import PdfReader
        from pypdf.generic import DecodedStreamObject, NameObject
        pdf = io.BytesIO()
        writer = PdfWriter()
        writer.add_blank_page(100, 100)
        page = writer.add_blank_page(100, 100)
        content = DecodedStreamObject()
        content.set_data(b"0 0 1 rg 0 0 100 100 re f\n% SECRET_RECEIPT")
        page[NameObject("/Contents")] = writer._add_object(content)
        writer.add_metadata({"/Title": "SECRET_RECEIPT"})
        writer.write(pdf)
        key = str(uuid4())
        fields = {"id": key, "kind": "ticket", "keep_original": "true", "pages": "2",
                  "redactions": json.dumps([{"page": 2, "rect": [0.2, 0.2, 0.8, 0.8]}])}
        def upload():
            return self.client.post("/api/assets", {**fields, "file": SimpleUploadedFile("private.pdf", pdf.getvalue())},
                                    headers=self.a)
        result = upload()
        self.assertEqual(result.status_code, 201, result.content)
        original = result.json()["original_id"]
        self.assertEqual(upload().json()["original_id"], original)
        self.assertEqual(self.raw(original, self.a), pdf.getvalue())
        self.assertEqual(self.client.get("/api/assets/" + original, headers=self.b).status_code, 404)
        library = self.client.get("/api/assets", headers=self.a).json()["assets"]
        self.assertEqual(library[0]["original_id"], original)
        self.assertEqual(self.client.get("/api/assets", headers=self.b).json()["assets"], [])
        self.assertEqual(self.client.get("/api/assets/" + key, headers=self.b).status_code, 404)
        msg = str(uuid4())
        self.assertEqual(self.client.post("/api/messages", {"id": msg, "asset_id": key},
                                          content_type="application/json", headers=self.a).status_code, 200)
        redacted = self.raw(key, self.b)
        self.assertEqual(len(PdfReader(io.BytesIO(redacted)).pages), 1)
        self.assertNotIn(b"SECRET_RECEIPT", redacted)
        with pdfium.PdfDocument(redacted) as shared:
            page = shared[0]
            bitmap = page.render(scale=1)
            pixels = bitmap.to_pil().convert("RGB")
            self.assertLess(max(pixels.getpixel((pixels.width // 2, pixels.height // 2))), 15)
            self.assertGreater(pixels.getpixel((2, 2))[2], 180)
            bitmap.close()
            page.close()
        self.client.delete("/api/messages/" + msg, headers=self.a)
        self.assertEqual(self.client.get("/api/assets/" + key, headers=self.b).status_code, 404)
        self.assertEqual(self.raw(original, self.a), pdf.getvalue())
        self.client.post("/api/disconnect", {}, content_type="application/json", headers=self.b)
        self.assertEqual(self.client.get("/api/assets/" + original, headers=self.a).status_code, 401)

    def test_private_upload_and_client_filtered_share_cannot_publish_original(self):
        raw = picture()
        options = {"kind": "photo", "visibility": "private", "keep_original": "true"}
        masked = io.BytesIO()
        Image.new("RGB", (24, 18), "black").save(masked, "PNG")
        result = self.client.post("/api/assets", {**options, "file": SimpleUploadedFile("image.jpg", raw),
            "share_file": SimpleUploadedFile("clean.png", masked.getvalue())}, headers=self.a)
        self.assertEqual(result.status_code, 201, result.content)
        stored = result.json()
        for identifier in (stored["id"], stored["original_id"]):
            answer = self.client.post("/api/messages", {"id": str(uuid4()), "asset_id": identifier},
                                      content_type="application/json", headers=self.a)
            self.assertEqual(answer.status_code, 404)
            self.assertEqual(self.client.get("/api/assets/" + identifier, headers=self.b).status_code, 404)
        self.assertEqual(self.raw(stored["original_id"], self.a), raw)
        image = Image.open(io.BytesIO(self.raw(stored["id"], self.a)))
        self.assertEqual(image.convert("RGB").getpixel((12, 9)), (0, 0, 0))

    def test_invalid_redaction_never_falls_back_to_full_source(self):
        result = self.client.post("/api/assets", {"kind": "ticket", "file": SimpleUploadedFile("photo.jpg", picture()),
            "redactions": json.dumps([{"page": 2, "rect": [0.2, 0.4, 1, 1]}])}, headers=self.a)
        self.assertEqual(result.status_code, 400)
        self.assertFalse(Asset.objects.exists())

    def test_deleted_file_rejects_offline_retry_and_old_result_after_withdrawal(self):
        key = str(uuid4())
        def upload():
            return self.client.post("/api/assets", {"id": key, "kind": "photo",
                "file": SimpleUploadedFile("me.jpg", picture())}, headers=self.a)
        self.assertEqual(upload().status_code, 201)
        activity = str(uuid4())
        response = self.client.post("/api/activities", {"id": activity, "title": "电影院", "status": "done",
            "date": "2026-10-01"}, content_type="application/json", headers=self.a)
        self.assertEqual(response.status_code, 200)
        for header, body in [(self.a, {"asset_id": key}), (self.b, {"text": "想再来一次"})]:
            result = self.client.post(f"/api/activities/{activity}/contributions",
                {"id": str(uuid4()), **body}, content_type="application/json", headers=header)
            self.assertEqual(result.status_code, 200)
        self.assertEqual(self.raw(key, self.b)[:2], b"\xff\xd8")
        ArtTask.objects.filter(kind="resident").update(status="failed")
        old = claim()
        self.assertEqual(old.kind, "scene")
        self.assertEqual(self.client.delete("/api/assets/" + key, headers=self.a).status_code, 200)
        self.assertEqual(self.client.get("/api/assets/" + key, headers=self.b).status_code, 404)
        self.assertEqual(upload().status_code, 409)
        publish(old, prepare(picture(), "art"))
        self.assertFalse(Asset.objects.filter(source="generated").exists())
        self.assertFalse(ArtTask.objects.filter(kind="scene", active=True).exists())
