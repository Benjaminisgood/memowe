from django.db import migrations, models
import django.db.models.deletion


def existing_photos(apps, schema_editor):
    db = schema_editor.connection.alias
    messages = apps.get_model("core", "Message").objects.using(db)
    Attachment = apps.get_model("core", "NpcChatAttachment")
    assets = apps.get_model("artmedia", "Asset").objects.using(db)
    visible = messages.filter(withdrawn=False, asset_id__isnull=False)
    photos = assets.filter(pk__in=visible.values("asset_id"), kind="photo", visibility="shared", source="upload")
    for asset in photos.only("id", "workspace_id", "original_name").iterator(chunk_size=500):
        keys = visible.filter(asset_id=asset.id, space_id=asset.workspace_id).values_list("id", flat=True)
        Attachment.objects.using(db).bulk_create((
            Attachment(message_id=key, kind="photo", name=asset.original_name, photo_id=asset.id)
            for key in keys.iterator(chunk_size=500)
        ), batch_size=500)


class Migration(migrations.Migration):
    dependencies = [("core", "0022_message_edit_version"), ("artmedia", "0003_removedupload")]
    operations = [
        migrations.CreateModel(name="NpcChatAttachment", fields=[
            ("message", models.OneToOneField(on_delete=django.db.models.deletion.CASCADE, primary_key=True,
                related_name="npc_attachment", serialize=False, to="core.message", to_field="id")),
            ("kind", models.CharField(max_length=8)),
            ("name", models.CharField(max_length=160)),
            ("content", models.BinaryField(null=True)),
            ("digest", models.CharField(blank=True, max_length=64)),
            ("photo", models.ForeignKey(null=True, on_delete=django.db.models.deletion.CASCADE, to="artmedia.asset")),
        ]),
        migrations.RunPython(existing_photos, migrations.RunPython.noop),
    ]
