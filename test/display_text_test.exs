defmodule ScenicWidgets.DisplayTextTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.DisplayText

  # QA B-338: a newline in a file name broke its tree row and tab over two
  # lines; a tab was a missing-glyph box.
  test "control characters are drawn as their pictures, on one line" do
    assert DisplayText.visible("line\nbreak.txt") == "line␊break.txt"
    assert DisplayText.visible("tab\tname.txt") == "tab␉name.txt"
    assert DisplayText.visible("cr\r\nlf") == "cr␍␊lf"
    assert DisplayText.visible(<<0, ?a, 0x1F, 0x7F>>) == "␀a␟␡"
  end

  test "everything else is left as it is" do
    for name <- ["notes.txt", " lead space.txt", "café ☕ 👍🏽.md", "עברית", "", "␊ already"] do
      assert DisplayText.visible(name) == name
    end
  end

  test "a name that is not valid UTF-8 still passes through" do
    assert DisplayText.visible(<<0xFF, ?\n, 0xFE>>) == <<0xFF>> <> "␊" <> <<0xFE>>
  end
end
