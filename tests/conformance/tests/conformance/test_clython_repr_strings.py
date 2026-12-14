"""
Clython conformance tests for repr() of strings.

repr() is specified to produce output that can be read back as a Python
literal: eval(repr(x)) == x. That requires escaping backslashes and control
characters, and choosing a quote character the string body does not contain.

CPython's algorithm (see issue #221):
  1. Use single quotes normally.
  2. If the body contains ' and no ", use double quotes instead.
  3. Otherwise escape ' as \\'.
  4. Escape backslash first, then \\n / \\r / \\t, then remaining
     non-printables as \\xNN / \\uNNNN / \\UNNNNNNNN.

Expected values here are written as the exact characters CPython prints, so
they are compared against Clython's stdout verbatim.
"""

import os
import subprocess
import pytest

CLYTHON_BIN = os.environ.get("CLYTHON_BIN")

pytestmark = pytest.mark.skipif(
    not CLYTHON_BIN, reason="CLYTHON_BIN not set — skipping Clython-specific tests"
)


def clython_run(source: str, *, timeout: int = 30):
    result = subprocess.run(
        [CLYTHON_BIN, "-c", source],
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    return result.stdout.strip(), result.stderr.strip(), result.returncode


# ─── Quote selection ───


@pytest.mark.parametrize(
    "expr,expected",
    [
        # Rule 1: single quotes by default.
        ("repr('abc')", "'abc'"),
        ("repr('')", "''"),
        ("repr('a b')", "'a b'"),
        # Rule 2: contains ' and no " → switch to double quotes.
        ('repr("a\'b")', "\"a'b\""),
        ('repr("\'")', "\"'\""),
        # Contains " but no ' → stay with single quotes, leave " bare.
        ("repr('a\"b')", "'a\"b'"),
        ("repr('\"')", "'\"'"),
        # Rule 3: contains both → single quotes, escape the '.
        ("""repr('a\\'b"c')""", "'a\\'b\"c'"),
    ],
)
def test_repr_quote_selection(expr, expected):
    out, err, rc = clython_run("print(%s)" % expr)
    assert rc == 0, err
    assert out == expected


# ─── Escape sequences ───


@pytest.mark.parametrize(
    "expr,expected",
    [
        ("repr('a\\nb')", "'a\\nb'"),
        ("repr('a\\tb')", "'a\\tb'"),
        ("repr('a\\rb')", "'a\\rb'"),
        # Backslash must be doubled.
        ("repr(chr(92))", "'\\\\'"),
        # Backslash is escaped FIRST. A literal backslash followed by a
        # literal 'n' is '\\\\n' — if backslash were escaped last, the
        # backslash inserted for a real newline would get doubled too.
        ("repr(chr(92) + 'n')", "'\\\\n'"),
        ("repr(chr(92) + chr(10))", "'\\\\\\n'"),
        # Non-printables become hex escapes, lowercase.
        ("repr(chr(0))", "'\\x00'"),
        ("repr(chr(7))", "'\\x07'"),
        ("repr(chr(8))", "'\\x08'"),
        ("repr(chr(11))", "'\\x0b'"),
        ("repr(chr(12))", "'\\x0c'"),
        ("repr(chr(27))", "'\\x1b'"),
        ("repr(chr(127))", "'\\x7f'"),
        ("repr(chr(160))", "'\\xa0'"),
        # Printable non-ASCII is left alone.
        ("repr(chr(233))", "'é'"),
        # Non-printable above U+00FF uses \\uNNNN / \\UNNNNNNNN.
        ("repr(chr(8232))", "'\\u2028'"),
        ("repr(chr(8203))", "'\\u200b'"),
        ("repr(chr(1114110))", "'\\U0010fffe'"),
    ],
)
def test_repr_escapes(expr, expected):
    out, err, rc = clython_run("print(%s)" % expr)
    assert rc == 0, err
    assert out == expected


# ─── Containers share the string repr path ───


@pytest.mark.parametrize(
    "expr,expected",
    [
        ("['a\\nb']", "['a\\nb']"),
        ("['a\\tb']", "['a\\tb']"),
        ("[chr(92)]", "['\\\\']"),
        ("[\"a'b\"]", "[\"a'b\"]"),
        ("('a\\nb',)", "('a\\nb',)"),
        ("{'k': 'a\\nb'}", "{'k': 'a\\nb'}"),
        # Dict keys go through a separate repr path that had the same bug.
        ("{\"a'b\": 'x\\ty'}", "{\"a'b\": 'x\\ty'}"),
    ],
)
def test_repr_in_containers(expr, expected):
    """print(container) uses repr on the elements, not str."""
    out, err, rc = clython_run("print(%s)" % expr)
    assert rc == 0, err
    assert out == expected


# ─── Round-tripping ───


@pytest.mark.parametrize(
    "literal",
    [
        "'abc'",
        "''",
        "'a b'",
        '"a\'b"',
        "'a\"b'",
        """'a\\'b"c'""",
        "chr(92)",
        "chr(92) + 'n'",
        "'a\\nb'",
        "'a\\tb'",
        "'a\\rb'",
        "chr(0)",
        "chr(7)",
        "chr(127)",
        "chr(160)",
        "chr(233)",
        "chr(8232)",
    ],
)
def test_repr_round_trips(literal):
    """eval(repr(x)) == x — the defining property of repr()."""
    out, err, rc = clython_run("x = %s\nprint(eval(repr(x)) == x)" % literal)
    assert rc == 0, err
    assert out == "True"


def test_repr_quote_output_is_parseable():
    """The issue's worst case: 'a'b' is not valid Python at all.

    Re-parsing repr output must yield the original string back.
    """
    out, err, rc = clython_run(
        "s = \"a'b\"\n"
        "r = repr(s)\n"
        "print(r)\n"
        "print(eval(r) == s)"
    )
    assert rc == 0, err
    assert out == "\"a'b\"\nTrue"


def test_repr_newline_is_not_literal():
    """repr('a\\nb') must be one line, not two."""
    out, err, rc = clython_run("print(repr('a\\nb'))")
    assert rc == 0, err
    assert "\n" not in out
    assert out == "'a\\nb'"
