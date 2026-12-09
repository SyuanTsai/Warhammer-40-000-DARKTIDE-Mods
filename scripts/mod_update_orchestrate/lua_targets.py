"""Literal `mod:io_dofile("<path>")` targets, matching the Skill's Lua token rules.

Ports the parts of the Skill's `Get-LuaTokens`, `ConvertFrom-LuaKeyString` and
`Get-IoDofileLiteralTargets` (LuaLocalizationScanner.psm1) that decide which
paths a localization file io_dofiles: comments are skipped, short strings
decode every Lua escape, long strings follow the long-bracket rules, and only
the token sequence `mod : io_dofile ( <string> )` yields a target. A lexical
error yields no targets; the Skill rejects such a document anyway.
"""

import re

_WHITESPACE = " \t\n\r\f\v"
_LONG_OPEN = re.compile(r"\[(=*)\[")
_OPERATORS = ("...", "..", "==", "~=", "<=", ">=", "//", "<<", ">>", "::")
_IDENTIFIER_START = re.compile(r"[A-Za-z_\u0080-\U0010ffff]")
_IDENTIFIER_PART = re.compile(r"[A-Za-z0-9_\u0080-\U0010ffff]")
_NUMBER_PART = re.compile(r"[A-Za-z0-9._\u0080-\U0010ffff]")
_HEX_PREFIX = re.compile(r"0_*[xX]")
_DIGITS = "0123456789"


class LuaLexicalError(ValueError):
    pass


def _tokens(text):
    tokens = []
    index, length = 0, len(text)
    while index < length:
        character = text[index]
        if character in _WHITESPACE:
            index += 1
            continue
        if text.startswith("--", index):
            long_comment = _LONG_OPEN.match(text, index + 2)
            if long_comment:
                closing = "]" + long_comment.group(1) + "]"
                end = text.find(closing, long_comment.end())
                if end < 0:
                    raise LuaLexicalError("unterminated long comment")
                index = end + len(closing)
            else:
                while index < length and text[index] not in "\n\r":
                    index += 1
            continue
        if character in "\"'":
            start, index = index, index + 1
            while True:
                if index >= length:
                    raise LuaLexicalError("unterminated quoted string")
                current = text[index]
                if current == "\\":
                    index += 1
                    if index >= length:
                        raise LuaLexicalError("unterminated quoted string")
                    escaped = text[index]
                    index += 1
                    if escaped == "z":
                        while index < length and text[index] in _WHITESPACE:
                            index += 1
                    elif escaped in "\n\r" and index < length and text[index] in "\n\r" and text[index] != escaped:
                        index += 1
                    continue
                if current in "\n\r":
                    raise LuaLexicalError("unescaped newline in quoted string")
                index += 1
                if current == character:
                    break
            tokens.append(("string", text[start:index]))
            continue
        if character == "[":
            long_string = _LONG_OPEN.match(text, index)
            if long_string:
                closing = "]" + long_string.group(1) + "]"
                end = text.find(closing, long_string.end())
                if end < 0:
                    raise LuaLexicalError("unterminated long string")
                tokens.append(("string", text[index:end + len(closing)]))
                index = end + len(closing)
                continue
            if text.startswith("[=", index):
                raise LuaLexicalError("invalid long delimiter")
        if _IDENTIFIER_START.match(character):
            start, index = index, index + 1
            while index < length and _IDENTIFIER_PART.match(text[index]):
                index += 1
            tokens.append(("identifier", text[start:index]))
            continue
        if character in _DIGITS or (character == "." and index + 1 < length and text[index + 1] in _DIGITS):
            # Numbers never form part of a target; consume them exactly like the Skill: a sign continues
            # the numeral only right after the exponent letter (p/P for 0x numerals, e/E otherwise),
            # where underscores do not count as the previous character.
            start = index
            exponent = "p" if _HEX_PREFIX.match(text, start) else "e"
            previous = character
            while index < length and (_NUMBER_PART.match(text[index]) or
                                      (text[index] in "+-" and previous.casefold() == exponent)):
                if text[index] != "_":
                    previous = text[index]
                index += 1
            tokens.append(("number", text[start:index]))
            continue
        width = next((len(op) for op in _OPERATORS if text.startswith(op, index)), 1)
        tokens.append(("symbol", text[index:index + width]))
        index += width
    return tokens


def _decode(literal):
    """Decode one Lua string token to text; raise ValueError when it is not valid UTF-8."""
    if literal.startswith("["):
        match = re.fullmatch(r"\[(=*)\[(.*)\]\1\]", literal, re.DOTALL)
        if not match:
            raise ValueError("malformed long string")
        content = match.group(2)
        for newline in ("\r\n", "\n\r", "\n", "\r"):
            if content.startswith(newline):
                content = content[len(newline):]
                break
        return re.sub(r"\r\n|\n\r|\r|\n", "\n", content)
    content, data, index = literal[1:-1], bytearray(), 0
    simple = {"a": 7, "b": 8, "f": 12, "n": 10, "r": 13, "t": 9, "v": 11, "\\": 92, '"': 34, "'": 39}
    while index < len(content):
        current = content[index]
        if current != "\\":
            data += current.encode("utf-8", "surrogatepass")
            index += 1
            continue
        index += 1
        if index >= len(content):
            raise ValueError("incomplete escape")
        escaped = content[index]
        if escaped in _DIGITS:
            digits = re.match(r"[0-9]{1,3}", content[index:]).group(0)
            if int(digits) > 255:
                raise ValueError("decimal escape exceeds one byte")
            data.append(int(digits))
            index += len(digits)
        elif escaped in simple:
            data.append(simple[escaped])
            index += 1
        elif escaped in "\n\r":
            index += 1
            if index < len(content) and content[index] in "\n\r" and content[index] != escaped:
                index += 1
            data.append(10)
        elif escaped == "z":
            index += 1
            while index < len(content) and content[index] in _WHITESPACE:
                index += 1
        elif escaped == "x":
            pair = content[index + 1:index + 3]
            if not re.fullmatch(r"[0-9A-Fa-f]{2}", pair):
                raise ValueError("hexadecimal escape needs two digits")
            data.append(int(pair, 16))
            index += 3
        elif escaped == "u":
            match = re.match(r"u\{([0-9A-Fa-f]+)\}", content[index:])
            if not match or int(match.group(1), 16) > 0x10FFFF:
                raise ValueError("malformed Unicode escape")
            data += chr(int(match.group(1), 16)).encode("utf-8", "surrogatepass")
            index += match.end()
        else:
            raise ValueError("invalid escape")
    return data.decode("utf-8")


def io_dofile_literal_targets(source):
    """Decoded targets of `mod:io_dofile(<one string literal>)` calls in *source* bytes."""
    try:
        tokens = _tokens(source.decode("utf-8-sig"))
    except (UnicodeDecodeError, LuaLexicalError):
        return set()
    targets = set()
    for index in range(len(tokens) - 5):
        if (tokens[index] == ("identifier", "mod") and tokens[index + 1][1] == ":"
                and tokens[index + 2] == ("identifier", "io_dofile") and tokens[index + 3][1] == "("
                and tokens[index + 4][0] == "string" and tokens[index + 5][1] == ")"):
            try:
                targets.add(_decode(tokens[index + 4][1]))
            except (ValueError, UnicodeDecodeError):
                continue
    return targets
