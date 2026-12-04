from django.db import migrations, models


def backfill_summaries(apps, schema_editor):
    rooms = apps.get_model("chat_play", "PlayRoom").objects.using(schema_editor.connection.alias)
    for room in rooms.only("id", "kind", "state").iterator(chunk_size=16):
        state = room.state
        if not state:
            continue
        phase = state.get("phase")
        summary = {"active": phase != "done", "has_result": room.kind in ("draw", "guess", "dinner") and phase == "done"}
        if room.kind == "listen":
            summary["acknowledged"] = phase == "active" and bool(state.get("acknowledged"))
        if room.kind == "guess":
            summary["source_id"] = state.get("source_id")
        if room.kind == "code":
            summary["codes"] = [{"id": rule["id"], "phrase": rule["phrase"]} for rule in state.get("rules", [])]
            summary["source_id"] = (state.get("event") or {}).get("source_id")
        rooms.filter(pk=room.pk).update(summary=summary)


class Migration(migrations.Migration):
    dependencies = [("chat_play", "0001_initial")]
    operations = [
        migrations.AddField("playroom", "summary", models.JSONField(default=dict)),
        migrations.RunPython(backfill_summaries, migrations.RunPython.noop),
    ]
