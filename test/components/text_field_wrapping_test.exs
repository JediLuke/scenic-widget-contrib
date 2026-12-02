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

  # Widths wider than every indent here: an indent wider than the whole line
  # has no sensible layout (its spaces split like any word, as above).
  test "word wrapping loses no grapheme: segments and the spaces at their breaks rebuild the line" do
    lines = ["    abcdefghijklmnopqrstuvwxyz", "  one two  three   four", "x", "   ", " a"]

    for line <- lines, width <- 5..12 do
      segments = Wrapping.word(line, width, &String.length/1)
      assert rebuild(segments, line) == line, "#{inspect(line)} at #{width}: #{inspect(segments)}"
    end
  end

  # The renderer's rule (`find_cursor_in_wrapped_lines`): a segment after the
  # first starts past the spaces the break consumed.
  defp rebuild([first | rest], line) do
    Enum.reduce(rest, first, fn segment, built ->
      skipped =
        line
        |> String.slice(String.length(built)..-1//1)
        |> String.graphemes()
        |> Enum.take_while(&(&1 == " "))

      built <> Enum.join(skipped) <> segment
    end)
  end

  test "every produced segment fits unless one grapheme itself is too wide" do
    for mode <- [&Wrapping.word/3, &Wrapping.character/3], width <- 1..12 do
      segments = mode.("one extraordinarilylongtoken three", width, &String.length/1)
      assert Enum.all?(segments, &(String.length(&1) <= width))
    end
  end
end
