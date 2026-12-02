defmodule ScenicWidgets.TextField.Wrapping do
  @moduledoc """
  Pure text wrapping shared by TextField layout, rendering, and scrolling.

  Word mode prefers whitespace boundaries. A single token wider than the
  viewport falls back to grapheme wrapping, which prevents long identifiers
  and URLs from escaping the editor pane. A line's leading spaces stay on its
  first segment, so an indent survives wrapping and the first segment starts
  at the line's first column (the renderer maps the caret that way).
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
        # The indent rides on the first word, so it stays on the first
        # segment (an indented word too long for a line splits hard with
        # its indent) instead of being folded away as empty words.
        rest = String.trim_leading(line, " ")
        indent = binary_part(line, 0, byte_size(line) - byte_size(rest))
        [first | words] = String.split(rest, " ")

        words
        |> Enum.reduce(
          place_word(indent <> first, {[], ""}, max_width, measure),
          &place_word(&1, &2, max_width, measure)
        )
        |> finish()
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

  defp place_word(word, {lines, current}, max_width, measure) do
    candidate = if current == "", do: word, else: current <> " " <> word

    cond do
      measure.(candidate) <= max_width ->
        {lines, candidate}

      current != "" ->
        place_word(word, {lines ++ [current], ""}, max_width, measure)

      true ->
        chunks = split_graphemes(word, max_width, measure)
        {lines ++ Enum.drop(chunks, -1), List.last(chunks, "")}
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
