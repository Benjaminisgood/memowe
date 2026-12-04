import io
import json
from pathlib import Path
from zipfile import ZipFile

from PIL import Image, PngImagePlugin

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase

from .models import PlaceVoiceNote
from .tests import ApiMixin, uid


# A real 0.12-second AAC-LC recording, mono at 16 kHz, encoded inside an M4A container.
RECORDING = (Path(__file__).parent / "testdata" / "short-aac.m4a").read_bytes()


class PlaceInteractionTests(ApiMixin, TestCase):
    def setUp(self):
        self.pair()
        self.activity = self.create_activity(places=["看晚霞的长椅"], location_pins=[
            {"place": "看晚霞的长椅", "latitude": 30, "longitude": 121, "kind": "park"}])
        self.place = self.snapshot(self.bt)["planet"]["locations"][0]["id"]
        self.path = f"planet/locations/{self.place}/voice-notes"
        self.other = self.api("POST", "spaces", {"name": "另一个空间"})["token"]
        self.input = {"id": uid(), "anchor_x": 0, "anchor_y": .75, "anchor_z": 1, "model_version": 0}

    def send(self, data, token=None, raw=RECORDING, status=200, path=None):
        result = self.client.post("/api/" + (path or self.path), {
            **data, "file": SimpleUploadedFile("voice.m4a", raw, "audio/mp4"),
        }, headers={"Authorization": "Bearer " + (token or self.at)})
        self.assertEqual(result.status_code, status, result.content[:256])
        return result.json()

    def play(self, key, token, status=200):
        result = self.client.get(f"/api/{self.path}/{key}/audio", headers={"Authorization": "Bearer " + token})
        self.assertEqual(result.status_code, status)
        if status == 200:
            self.assertEqual(result["Content-Type"], "audio/mp4")
            self.assertIn("no-store", result["Cache-Control"])
            return b"".join(result.streaming_content)

    def archive(self, token, request_id=None):
        query = f"?scope=shared&request_id={request_id}" if request_id else ""
        r = self.client.get("/api/export" + query, headers={"Authorization": "Bearer " + token})
        self.assertEqual(r.status_code, 200)
        with ZipFile(io.BytesIO(b"".join(r.streaming_content))) as z:
            return json.loads(z.read("memowe.json")), {f: z.read(f) for f in z.namelist() if f.startswith("voice-notes/")}

    def test_invitation_card_and_revocation(self):
        key = uid()
        msg = {"id": key, "place_invite_id": self.place}
        self.api("POST", "messages", msg, self.at)
        snap = self.snapshot(self.bt)
        self.assertEqual(snap["messages"][0]["place_invite_id"], self.place)
        self.api("POST", "messages", msg, self.at)
        self.assertEqual(self.snapshot(self.bt)["version"], snap["version"])
        self.api("POST", "messages", {**msg, "id": uid()}, self.other, expected=404)
        self.api("POST", "messages", {**msg, "id": uid(), "activity_id": self.activity}, self.at, expected=400)
        self.api("POST", "messages", {**msg, "place_invite_id": uid()}, self.at, expected=409)
        self.assertEqual(self.archive(self.at)[0]["messages"][0]["place_invite_id"], self.place)
        self.api("DELETE", f"messages/{key}", token=self.bt, expected=403)
        self.api("DELETE", f"messages/{key}", token=self.at)
        self.assertIsNone(self.snapshot(self.bt)["messages"][0]["place_invite_id"])

    def test_list_play_reply_old_revision_and_withdraw(self):
        key = self.send(self.input)["id"]
        version = self.snapshot(self.bt)["version"]
        self.send(self.input)
        self.assertEqual(self.snapshot(self.bt)["version"], version)
        self.send({**self.input, "anchor_x": .3}, status=409)
        self.assertEqual(self.play(key, self.bt), RECORDING)
        self.play(key, self.other, 404)
        self.api("GET", self.path, token=self.other, expected=404)
        self.api("GET", self.path, expected=401)
        # Even if an uploader now replaces the landmark, its old recordings keep their original anchor.
        from .models import MapLocation
        MapLocation.objects.filter(pk=self.place).update(model_version=1)
        self.send({**self.input, "id": uid()}, status=409)
        reply = self.send({"id": uid(), "reply_to": key, "model_version": 1, "anchor_x": .4}, self.bt)["id"]
        notes = self.api("GET", self.path, token=self.at)["notes"]
        self.assertEqual([n["id"] for n in notes], [key, reply])
        self.assertEqual((notes[1]["anchor_x"], notes[1]["anchor_y"], notes[1]["anchor_z"], notes[1]["model_version"]),
                         (0, .75, 1, 0))
        self.assertEqual(notes[1]["reply_to"], key)
        self.api("DELETE", f"{self.path}/{key}", token=self.bt, expected=403)
        personal, files = self.archive(self.bt)
        self.assertEqual([(n["id"], n["reply_to"]) for n in personal["voice_notes"]], [(reply, None)])
        self.assertEqual(list(files.values()), [RECORDING])
        consent = self.api("POST", "export/requests", token=self.at)["id"]
        self.api("POST", f"export/requests/{consent}/approve", token=self.bt)
        shared, files = self.archive(self.bt, consent)
        self.assertEqual(len(files), 2)
        self.assertEqual(shared["voice_notes"][1]["reply_to"], key)
        self.api("DELETE", f"{self.path}/{key}", token=self.at)
        self.play(key, self.at, 404)
        self.send(self.input)
        self.assertEqual(bytes(PlaceVoiceNote.objects.get(pk=key).content), b"")
        self.assertEqual(self.play(reply, self.at), RECORDING)
        self.send({"id": uid(), "reply_to": key}, self.bt, status=404)
        self.assertEqual([n["id"] for n in self.api("GET", self.path, token=self.bt)["notes"]], [reply])

    def test_mixed_notes_replies_images_and_withdrawal_on_both_phones(self):
        path = self.path.replace("voice-notes", "notes")
        data = {**self.input, "kind": "text", "text": "长椅上那朵花还开着。"}
        key = self.api("POST", path, data, self.at)["id"]
        version = self.snapshot(self.bt)["version"]
        self.api("POST", path, data, self.at)
        self.assertEqual(self.snapshot(self.bt)["version"], version)
        self.api("POST", path, {**data, "text": "改写"}, self.at, 409)
        self.api("POST", path, {**data, "id": uid(), "text": "   "}, self.at, 400)
        self.api("POST", path, {**data, "id": uid(), "text": "字" * 2001}, self.at, 400)
        self.api("POST", path, {**data, "id": uid()}, self.other, 404)

        output = io.BytesIO()
        meta = PngImagePlugin.PngInfo()
        meta.add_text("Description", "internal-camera-location")
        Image.new("RGBA", (4, 5), (0, 90, 20, 127)).save(output, "PNG", pnginfo=meta)
        image = uid()
        def upload(raw, expected):
            response = self.client.post("/api/" + path, {"id": image, "kind": "photo", "reply_to": key,
                "text": "那天的长椅", "file": SimpleUploadedFile("bench.png", raw, "image/png")},
                headers={"Authorization": "Bearer " + self.bt})
            self.assertEqual(response.status_code, expected)

        upload(b"invalid", 415)
        upload(output.getvalue(), 200)
        upload(output.getvalue(), 200)
        self.assertEqual(self.api("GET", self.path, token=self.bt)["notes"], [])
        for token in (self.at, self.bt):
            text, photo = self.api("GET", path, token=token)["notes"]
            self.assertEqual((text["kind"], text["text"], photo["kind"], photo["reply_to"], photo["text"]),
                             ("text", data["text"], "photo", key, "那天的长椅"))
            self.assertEqual([photo[a] for a in ("anchor_x", "anchor_y", "anchor_z")], [0, .75, 1])

        media = f"{path}/{image}/media"
        self.api("GET", media, token=self.other, expected=404)
        self.api("GET", f"{path}/{key}/media", token=self.at, expected=404)
        picked = self.client.get("/api/" + media, headers={"Authorization": "Bearer " + self.at})
        self.assertEqual(picked["Content-Type"], "image/png")
        self.assertIn("no-store", picked["Cache-Control"])
        raw = b"".join(picked.streaming_content)
        self.assertNotIn(b"internal-camera-location", raw)
        self.assertEqual(Image.open(io.BytesIO(raw)).size, (4, 5))
        personal, _ = self.archive(self.bt)
        self.assertEqual(personal["place_notes"][0]["path"], f"place-notes/{image}.png")
        self.assertIsNone(personal["place_notes"][0]["reply_to"])
        self.assertEqual(personal["voice_notes"], [])

        self.api("DELETE", f"{path}/{key}", token=self.bt, expected=403)
        self.api("DELETE", f"{path}/{key}", token=self.at)
        self.assertEqual(PlaceVoiceNote.objects.get(pk=key).text, "")
        self.api("POST", path, data, self.at)
        self.assertEqual([n["id"] for n in self.api("GET", path, token=self.bt)["notes"]], [image])
        self.api("DELETE", f"{path}/{image}", token=self.bt)
        self.api("DELETE", f"{path}/{image}", token=self.bt)
        self.api("GET", media, token=self.at, expected=404)
        for token in (self.at, self.bt):
            self.assertEqual(self.api("GET", path, token=token)["notes"], [])
            self.assertEqual(self.archive(token)[0]["place_notes"], [])

    def test_invalid_audio_coordinates_targets_and_locked_landmarks(self):
        self.send(self.input, self.other, status=404)
        for invalid in ("NaN", "inf", 1.001):
            self.send({**self.input, "anchor_x": invalid}, status=400)
        self.send(self.input, raw=b"fake AAC", status=415)
        self.send(self.input, raw=RECORDING[:-35], status=415)
        self.send(self.input, raw=b"x" * (4 * 1024 * 1024 + 1), status=413)
        self.send({"id": uid(), "reply_to": uid()}, status=404)
        self.assertFalse(PlaceVoiceNote.objects.exists())
        key = self.send(self.input)["id"]
        self.api("DELETE", "activities/" + self.activity, token=self.at)
        self.send({**self.input, "id": uid()}, status=404)
        self.play(key, self.bt, 404)
        self.api("POST", "messages", {"id": uid(), "place_invite_id": self.place}, self.at, expected=404)
