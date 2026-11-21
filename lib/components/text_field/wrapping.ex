defmodule ScenicWidgets.TextField.Wrapping do
  @moduledoc """
  Pure text wrapping shared by TextField layout, rendering, and scrolling.

  Word mode prefers whitespace boundaries. A single token wider than the
  viewport falls back to grapheme wrapping, which prevents long identifiers
  and URLs from escaping the editor pane.
  """

  @type measure :: (String.t() -> number())

  @spec word(String.t(), number(), measure()) :: [String.t()]
  def word(line, max_width, measure) when is_binary(line) and is_function(measure, 1) do
    cond do
      line == "" ->
        [""]

      measure.(line) <= max_width ->
        [line]

      true ->
        line
        |> words()
        |> Enum.reduce({[], ""}, &place_word(&1, &2, max_width, measure))
        |> finish()
    end
  end

  # The indent rides on the first word. Split bare, its spaces became empty
  # words that place_word folded into nothing: the row was drawn unindented
  # while every source<->display map assumes the first row starts at column 0.
  #
  # A tab is a break point too (QA B-325), but unlike a space it is not
  # swallowed: it stays on the end of the word before it, so every row is
  # still a contiguous slice of the line. Words are {joiner, text}: the joiner
  # is what sits between a word and the one before it, " " or nothing.
  defp words(line) do
    rest = String.trim_leading(line, " ")
    indent = binary_part(line, 0, byte_size(line) - byte_size(rest))
    [first | others] = String.split(rest, " ")

    [{"", indent <> first} | Enum.map(others, &{" ", &1})]
    |> Enum.flat_map(fn {joiner, word} ->
      [head | tail] = split_after_tabs(word)
      [{joiner, head} | Enum.map(tail, &{"", &1})]
    end)
  end

  # "a\tb\t\tc" -> ["a\t", "b\t\t", "c"]; a leading run of tabs (an indent)
  # rides on the word after it.
  defp split_after_tabs(word) do
    case Regex.split(~r/(?<=\t)(?=[^\t])/, word) do
      [lead, next | more] ->
        if String.trim(lead, "\t") == "", do: [lead <> next | more], else: [lead, next | more]

      pieces ->
        pieces
    end
  end

  @spec character(String.t(), number(), measure()) :: [String.t()]
  def character(line, max_width, measure) when is_binary(line) and is_function(measure, 1) do
    cond do
      line == "" -> [""]
      measure.(line) <= max_width -> [line]
      true -> split_graphemes(line, max_width, measure)
    end
  end

  # A row's trailing tabs hang past its end, like the spaces swallowed at a
  # break, so they do not count against the width.
  defp place_word({joiner, word} = entry, {lines, current}, max_width, measure) do
    candidate = if current == "", do: word, else: current <> joiner <> word

    cond do
      measure.(String.trim_trailing(candidate, "\t")) <= max_width ->
        {lines, candidate}

      current != "" ->
        place_word(entry, {lines ++ [current], ""}, max_width, measure)

      # A token wider than the row is cut between graphemes, but its trailing
      # tabs still hang off its last row: cut with it, a tab that did not fit
      # started the next row and pushed that row's text a tab stop right.
      true ->
        body = String.trim_trailing(word, "\t")
        tabs = binary_part(word, byte_size(body), byte_size(word) - byte_size(body))
        chunks = split_graphemes(body, max_width, measure)
        {lines ++ Enum.drop(chunks, -1), List.last(chunks, "") <> tabs}
    end
  end

  defp split_graphemes(text, max_width, measure) do
    {chunks, current} =
      Enum.reduce(String.graphemes(text), {[], ""}, fn grapheme, {chunks, current} ->
        candidate = current <> grapheme

        cond do
          current == "" and measure.(candidate) > max_width -> {chunks ++ [grapheme], ""}
          measure.(candidate) <= max_width -> {chunks, candidate}
          true -> {chunks ++ [current], grapheme}
        end
      end)

    if current == "", do: chunks, else: chunks ++ [current]
  end

  defp finish({lines, ""}), do: if(lines == [], do: [""], else: lines)
  defp finish({lines, current}), do: lines ++ [current]
end
