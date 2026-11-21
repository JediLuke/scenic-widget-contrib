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

  test "every produced segment fits unless one grapheme itself is too wide" do
    for mode <- [&Wrapping.word/3, &Wrapping.character/3], width <- 1..12 do
      segments = mode.("one extraordinarilylongtoken three", width, &String.length/1)
      assert Enum.all?(segments, &(String.length(&1) <= width))
    end
  end

  # B-095: the first segment must start at source column 0, so a wrapped
  # indented line keeps its indent; the source<->display maps rely on it.
  test "a wrapped line keeps its leading indentation on its first row" do
    assert Wrapping.word("    alpha beta gamma", 14, &width/1) == ["    alpha beta", "gamma"]
  end

  # Columns with tabs expanded to stops of 4 from the row's start, as drawn.
  defp tabbed(text) do
    text
    |> String.graphemes()
    |> Enum.reduce(0, fn
      "\t", col -> col + 4 - rem(col, 4)
      _, col -> col + 1
    end)
  end

  # B-325: a tab is a break point too. Split only at spaces, a tab-separated
  # line was one token, char-wrapped mid-word (`word` / `5`).
  test "a tab-separated line breaks after a tab, never inside a word" do
    assert Wrapping.word("word5\tword5\tword5", 10, &tabbed/1) == ["word5\t", "word5\t", "word5"]
  end

  test "the tab at a break stays on the row before it and the indent rides on the first word" do
    assert Wrapping.word("\talpha\tbeta", 10, &tabbed/1) == ["\talpha\t", "beta"]
    assert Wrapping.word("a\t b", 5, &tabbed/1) == ["a\t", "b"]
  end

  test "the rows of a tab-separated line are contiguous slices of it" do
    for width <- 1..14 do
      line = "ab\tcd\t\tef\tgh"
      assert Enum.join(Wrapping.word(line, width, &tabbed/1)) == line
    end
  end

  # B-326: a word wider than the row is cut between graphemes; a tab after
  # it hangs off its last row too. Cut along with it, a tab that did not fit
  # started the next row and pushed that row's text a tab stop in.
  test "the tab after an oversized word hangs off the word's last row" do
    assert Wrapping.word("abcdefghij\tk", 5, &tabbed/1) == ["abcde", "fghij\t", "k"]
    assert Wrapping.word("abcdefg\t\tk", 5, &tabbed/1) == ["abcde", "fg\t\t", "k"]
  end
end
