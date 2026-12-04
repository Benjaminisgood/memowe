from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0014_place_invites_and_voice_notes")]
    operations = [
        migrations.AddField(model_name="message", name="memory_source_key",
                            field=models.CharField(max_length=64, blank=True, default="")),
    ]
