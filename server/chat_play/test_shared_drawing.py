import base64
import io
import tempfile
import uuid

from django.core.files.uploadedfile import SimpleUploadedFile
from django.test import TestCase
from PIL import Image, ImageDraw

from artmedia.models import Asset
from core.models import ChatSticker
from core.tests import ApiMixin, uid


class DrawingStickerTests(ApiMixin, TestCase):
    def test_save_retries_keep_transparent_art_and_partner_can_send_in_chat(self):
        self.pair()
        author = uuid.UUID(self.snapshot(self.at)['me']['id'])
        photo = Image.new('RGBA', (24, 24))
        ImageDraw.Draw(photo).line((4, 5, 19, 5), fill=(35, 83, 211, 255), width=2)
        ImageDraw.Draw(photo).line((8, 10, 8, 20), fill=(225, 21, 77, 255), width=2)
        out = io.BytesIO()
        photo.save(out, 'PNG')
        image = out.getvalue()
        asset_id = uuid.uuid5(author, 'chat-drawing:' + base64.b64encode(image).decode())
        sticker_id = uuid.uuid5(asset_id, '两个人画的怪猫')
        sticker = {'id': str(sticker_id), 'caption': '两个人画的怪猫', 'asset_id': str(asset_id), 'style': 'hug'}
        with tempfile.TemporaryDirectory() as directory, self.settings(MEMOWE_PRIVATE_ROOT=directory):
            # A failed upload response and a failed registration response can both be retried.
            for expected_status in (201, 200):
                response = self.client.post('/api/assets', {'id': str(asset_id), 'kind': 'photo', 'visibility': 'shared',
                    'file': SimpleUploadedFile('接画.png', image, 'image/png')}, headers={'Authorization': 'Bearer ' + self.at})
                self.assertEqual(response.status_code, expected_status)
                self.api('POST', 'stickers', sticker, token=self.at)
            self.assertEqual(Asset.objects.filter(pk=asset_id).count(), 1)
            self.assertEqual(ChatSticker.objects.filter(pk=sticker_id).count(), 1)
            listed = [s for s in self.snapshot(self.bt)['stickers'] if s['caption'] == sticker['caption']]
            self.assertEqual([s['asset_id'] for s in listed], [str(asset_id)])
            peer_image = self.client.get('/api/assets/' + str(asset_id), headers={'Authorization': 'Bearer ' + self.bt})
            with Image.open(io.BytesIO(b''.join(peer_image.streaming_content))) as restored:
                self.assertEqual(restored.mode, 'RGBA')
                self.assertEqual(restored.tobytes(), photo.tobytes())
            message = uid()
            self.api('POST', 'messages', {'id': message, 'sticker_id': str(sticker_id)}, token=self.bt)
            self.assertTrue(any(m['id'] == message and m['sticker_id'] == str(sticker_id) for m in self.snapshot(self.at)['messages']))
            stranger = self.api('POST', 'spaces', {'name': '陌生人'})['token']
            self.api('GET', 'assets/' + str(asset_id), token=stranger, expected=404)
