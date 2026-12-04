from django.db import migrations, models
import django.db.models.deletion


class Migration(migrations.Migration):
    dependencies = [("core", "0011_chat_memory_cards")]
    operations = [
        migrations.AddField(
            model_name="message", name="exhibit",
            field=models.ForeignKey(null=True, on_delete=django.db.models.deletion.SET_NULL,
                                    to="core.museumexhibit"),
        ),
    ]
