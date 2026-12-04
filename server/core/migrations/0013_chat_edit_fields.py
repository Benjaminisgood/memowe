from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [("core", "0012_chat_exhibit_links")]
    operations = [
        migrations.AddField("activity", "time_note", models.CharField(max_length=40, blank=True, default="")),
        migrations.AddField("museumexhibit", "parts", models.JSONField(null=True)),
        migrations.AddField("museumexhibit", "base_content", models.BinaryField(null=True)),
    ]
