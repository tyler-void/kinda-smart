from fractions import Fraction

from keyline.units import emu_to_pt, fmt_pt


def test_emu_to_pt_exact():
    assert emu_to_pt(12700) == 1
    assert emu_to_pt(6350) == Fraction(1, 2)
    assert isinstance(emu_to_pt(12700), Fraction)


def test_fmt_pt():
    assert fmt_pt(158750) == "12.5"
    assert fmt_pt(127000) == "10"
    assert fmt_pt(12700 * 3 + 127) == "3.01"
