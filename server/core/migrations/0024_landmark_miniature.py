from django.db import migrations, models
import django.db.models.deletion


def carry_over_street_models(apps, schema_editor):
    # Existing uploaded interiors were also the model shown on the street. Give
    # that appearance its own original; later edits to either slot are independent.
    db = schema_editor.connection.alias
    interiors = apps.get_model("core", "LandmarkModel").objects.using(db)
    miniatures = apps.get_model("core", "LandmarkMiniature").objects.using(db)
    locations = apps.get_model("core", "MapLocation").objects.using(db)
    spaces = apps.get_model("core", "Space").objects.using(db)
    for row in interiors.order_by("location_id").values(
        "location_id", "author_id", "name", "sha256", "size", "content"
    ).iterator(chunk_size=1):
        miniatures.create(**row)
    locations.filter(miniature__isnull=False).update(miniature_version=1)
    spaces.filter(pk__in=locations.filter(miniature__isnull=False).values("space_id")).update(
        content_version=models.F("content_version") + 1)


class Migration(migrations.Migration):
    dependencies = [("core", "0023_place_note_media")]
    operations = [
        migrations.AddField(model_name="maplocation", name="miniature_version",
                            field=models.PositiveIntegerField(default=0)),
        migrations.CreateModel(name="LandmarkMiniature", fields=[
            ("id", models.BigAutoField(auto_created=True, primary_key=True, serialize=False, verbose_name="ID")),
            ("name", models.CharField(max_length=180)),
            ("sha256", models.CharField(max_length=64)),
            ("size", models.PositiveIntegerField()),
            ("content", models.BinaryField()),
            ("preview", models.BinaryField(null=True)),
            ("preview_sha256", models.CharField(blank=True, max_length=64)),
            ("preview_size", models.PositiveIntegerField(default=0)),
            ("author", models.ForeignKey(on_delete=django.db.models.deletion.PROTECT, to="core.member")),
            ("location", models.OneToOneField(on_delete=django.db.models.deletion.CASCADE, related_name="miniature", to="core.maplocation")),
        ]),
        migrations.RunPython(carry_over_street_models, migrations.RunPython.noop),
    ]
