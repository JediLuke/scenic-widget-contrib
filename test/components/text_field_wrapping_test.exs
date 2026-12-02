defmodule ScenicWidgets.TextFieldWrappingTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.Wrapping

  defp width(text), do: String.length(text)

  test "word wrapping prefers complete words" do
    assert Wrapping.word("alpha beta gamma", 10, &width/1) == ["alpha beta", "gamma"]
  end

  test "an oversized word falls back to grapheme wrapping" do
    assert Wrapping.word("abcdefghijkl tail", 5, &width/1) == ["abcde", "fghij", "kl", "tail"]
  end

  test "character wrapping does not depend on word boundaries" do
    assert Wrapping.character("abc def", 4, &width/1) == ["abc ", "def"]
  end

  test "a wrapped line keeps its leading spaces on its first segment" do
    assert Wrapping.word("  alpha beta gamma", 12, &width/1) == ["  alpha beta", "gamma"]
  end

  test "an indented word longer than the line splits hard from its indent, no empty segment" do
    assert Wrapping.word("  abcdefghijkl tail", 5, &width/1) ==
             ["  abc", "defgh", "ijkl", "tail"]
  end

  test "a line of spaces wider than the width keeps every space" do
    assert Wrapping.word("       ", 3, &width/1) == ["   ", "   ", " "]
  end

  # Every indent width, wider than the line too (Merlinex M-426, F-339: a
  # hard-split indent draws its spaces on the second row).
  test "word wrapping loses no grapheme: segments and the spaces at their breaks rebuild the line" do
    lines = [
      "    abcdefghijklmnopqrstuvwxyz",
      "  one two  three   four",
      "x",
      "   ",
      " a",
      "            z end",
      "         abc def"
    ]

    for line <- lines, width <- 3..12 do
      segments = Wrapping.word(line, width, &String.length/1)
      assert rebuild(segments, line) == line, "#{inspect(line)} at #{width}: #{inspect(segments)}"
    end
  end

  # Each segment sits in the line where `segment_starts/2` says, and what
  # lies between two segments is only the spaces the break consumed.
  defp rebuild(segments, line) do
    segments
    |> Enum.zip(Wrapping.segment_starts(segments, line))
    |> Enum.reduce("", fn {segment, start}, built ->
      gap = String.slice(line, String.length(built), start - String.length(built))
      assert gap =~ ~r/^ *$/, "#{inspect(gap)} between segments of #{inspect(line)}"
      assert String.slice(line, start, String.length(segment)) == segment
      built <> gap <> segment
    end)
  end

  test "a break consumes its spaces; a hard-split indent keeps them on the next row" do
    assert Wrapping.segment_starts(["alpha", "beta"], "alpha   beta") == [0, 8]
    # 8 spaces + "z" at width 5: the second row draws the indent's last 3 spaces
    assert Wrapping.word("        z", 5, &String.length/1) == ["     ", "   z"]
    assert Wrapping.segment_starts(["     ", "   z"], "        z") == [0, 5]
    assert Wrapping.segment_starts(["abc ", "def"], "abc def") == [0, 4]
    assert Wrapping.segment_starts([], "") == []
  end

  test "every produced segment fits unless one grapheme itself is too wide" do
    for mode <- [&Wrapping.word/3, &Wrapping.character/3], width <- 1..12 do
      segments = mode.("one extraordinarilylongtoken three", width, &String.length/1)
      assert Enum.all?(segments, &(String.length(&1) <= width))
    end
  end
end
