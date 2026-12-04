from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0022_message_edit_version")]
    operations = [
        migrations.AddField(model_name="placevoicenote", name="kind", field=models.CharField(default="audio", max_length=5)),
        migrations.AddField(model_name="placevoicenote", name="text", field=models.TextField(blank=True, default="")),
        migrations.AddField(model_name="placevoicenote", name="mime_type", field=models.CharField(default="audio/mp4", max_length=32)),
    ]
