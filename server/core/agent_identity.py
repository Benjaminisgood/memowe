"""The assistant's shared display name and the matching rules for a real chat mention."""
import re
import unicodedata

from rest_framework import serializers

from .api import Unchanged, endpoint, parsed


def is_mentioned(text, name):
    body = unicodedata.normalize("NFKC", text).casefold().strip()
    if re.match(r"^@(?:\s|$)", body):
        return True
    aliases = sorted({"ai", unicodedata.normalize("NFKC", name).casefold()}, key=len, reverse=True)
    pattern = "|".join(re.escape(alias) for alias in aliases)
    # Allow Chinese prose immediately alongside a mention, but never a piece of an email address.
    return re.search(r"(?<![a-z0-9._+%@-])@(?:" + pattern + r")(?![a-z0-9_@+-]|\.[a-z0-9])", body) is not None


class NameInput(serializers.Serializer):
    name = serializers.CharField(trim_whitespace=False)

    def validate_name(self, name):
        normalized = unicodedata.normalize("NFKC", name)
        if ("@" in normalized or not any(unicodedata.category(c)[0] not in "CMZ" for c in name) or
                any((unicodedata.category(c)[0] == "C" and c != "\u200d") or c in "\u2028\u2029" for c in name)):
            raise serializers.ValidationError("请使用不含 @、换行或控制字符的名字")
        name = name.strip()
        if not 1 <= len(name) <= 24:
            raise serializers.ValidationError("名字需要 1 至 24 个字符")
        return name


@endpoint("PUT", versioned=True)
def name_setting(request, member):
    name = parsed(NameInput, request)["name"]
    if member.space.agent_name == name:
        return Unchanged(agent_name=name)
    member.space.agent_name = name
    member.space.save(update_fields=["agent_name"])
    return {"agent_name": name}
