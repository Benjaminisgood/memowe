"""Suggestions only. Classify a new utterance on this server without an external model."""
import re

_PATTERNS = {
    "dinner": (
        r"(?:吃|点|订|叫|想吃)(?:点|些|个|哪家|点儿|的是|的)?(?:啥|什么|哪家|哪种|哪儿|哪里)",
        r"(?:早饭|午餐|晚餐|晚饭|早餐|午饭|夜宵|外卖).{0,8}(?:怎么安排|去哪|有.*主意|要不要|选哪|没想好)",
        r"(?:晚上|中午|一会儿|今晚).{0,8}(?:去哪吃|去哪儿吃|去哪里吃|想吃点|想吃啥)",
        r"(?:不知道|没想好|纠结).{0,6}吃",
    ),
    "wishes": (
        r"(?:下次|改天|有空|有机会|哪天|等.{1,8}了).{0,12}(?:一起|想|去|试试|吃|看|逛|带你)",
        r"(?:想和你|想跟你|好想一起|我们找时间).{0,6}(?:去|看|吃|逛|试|听|学|做)",
    ),
    "listen": (
        r"(?:能|可以|想让你|能不能|要不要).{0,6}(?:听我|陪我聊|陪我说)",
        r"(?:听我说|想找你聊|陪我待|让我说完|我想跟你说说|我想和你说说)",
    ),
}
_OUTING = re.compile(r"(?:周末|休息日|明天|放假).{0,6}(?:干嘛|做什么|去哪|怎么过|有什么安排)")
_NEGATION = re.compile(r"(?:不想|别再|不用|不要)(?:再)?(?:聊|说|问|推荐|安排|陪我|听我|一起去)")


def suggestions(text, allowed):
    if _NEGATION.search(text):
        return []
    matches = []
    for kind, expressions in _PATTERNS.items():
        if kind in allowed and any(re.search(p, text) for p in expressions):
            matches.append((kind, "save" if kind == "wishes" else "open"))
    if "wishes" in allowed and _OUTING.search(text) and not any(k == "wishes" for k, _ in matches):
        matches.append(("wishes", "draw"))
    return matches
