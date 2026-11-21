defmodule ScenicWidgets.TextField.MatchingBrace do
  @moduledoc false

  @pairs %{"(" => ")", "[" => "]", "{" => "}"}
  @reverse Map.new(@pairs, fn {open, close} -> {close, open} end)

  @doc "Returns the brace beside the cursor and its matching partner, if any."
  def find(lines, {line, col}) when is_list(lines) do
    # This runs on every render: with no brace on the caret's own line,
    # read nothing else (QA B-060).
    if brace_beside?(Enum.at(lines, line - 1), col),
      do: find_in_document(lines, line, col),
      else: nil
  end

  defp brace_beside?(text, col) when is_binary(text) do
    Enum.any?([col, col - 1], fn c -> c >= 1 and brace?(String.at(text, c - 1)) end)
  end

  defp brace_beside?(nil, _col), do: false

  # Walk outward from the brace, lazily, and stop at its partner: tokenising
  # the whole document first took ~1.4 s a keystroke on a 100,000-line code
  # file whenever the caret sat beside a brace (QA B-354).
  defp find_in_document(lines, line, col) do
    graphemes = lines |> Enum.at(line - 1) |> String.graphemes()

    with {brace_col, brace} <- brace_at(graphemes, col),
         {:ok, match_position} <-
           walk(after_or_before(lines, line, graphemes, brace_col, brace), brace) do
      {{line, brace_col}, match_position}
    else
      _ -> nil
    end
  end

  # The right-hand grapheme wins over the left-hand one, as before.
  defp brace_at(graphemes, col) do
    Enum.find_value([col, col - 1], fn c ->
      char = if c >= 1, do: Enum.at(graphemes, c - 1)
      if char && brace?(char), do: {c, char}
    end)
  end

  # An opening brace looks forward through the rest of the document; a
  # closing one looks backward, nearest grapheme first.
  defp after_or_before(lines, line, graphemes, brace_col, brace)
       when is_map_key(@pairs, brace) do
    rest_of_line =
      graphemes |> Enum.drop(brace_col) |> Enum.with_index(brace_col + 1) |> positioned(line)

    later_lines =
      lines
      |> Stream.drop(line)
      |> Stream.with_index(line + 1)
      |> Stream.flat_map(fn {text, l} ->
        text |> String.graphemes() |> Enum.with_index(1) |> positioned(l)
      end)

    Stream.concat(rest_of_line, later_lines)
  end

  defp after_or_before(lines, line, graphemes, brace_col, _brace) do
    start_of_line =
      graphemes
      |> Enum.take(brace_col - 1)
      |> Enum.with_index(1)
      |> positioned(line)
      |> Enum.reverse()

    # Reversing the earlier lines is a walk of its own: do it only when the
    # partner is not on the caret's line.
    earlier_lines =
      [line - 1]
      |> Stream.flat_map(&(lines |> Enum.take(&1) |> Enum.with_index(1) |> Enum.reverse()))
      |> Stream.flat_map(fn {text, l} ->
        text |> String.graphemes() |> Enum.with_index(1) |> positioned(l) |> Enum.reverse()
      end)

    Stream.concat(start_of_line, earlier_lines)
  end

  defp positioned(indexed, line), do: Enum.map(indexed, fn {char, c} -> {char, {line, c}} end)

  defp walk(tokens, brace) do
    partner = Map.get(@pairs, brace) || Map.fetch!(@reverse, brace)

    Enum.reduce_while(tokens, {1, :error}, fn {char, position}, {depth, _} ->
      depth =
        cond do
          char == brace -> depth + 1
          char == partner -> depth - 1
          true -> depth
        end

      if depth == 0, do: {:halt, {0, {:ok, position}}}, else: {:cont, {depth, :error}}
    end)
    |> elem(1)
  end

  defp brace?(char), do: is_map_key(@pairs, char) or is_map_key(@reverse, char)
end
