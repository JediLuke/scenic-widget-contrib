defmodule ScenicWidgets.TextField.MatchingBrace do
  @moduledoc false

  @pairs %{"(" => ")", "[" => "]", "{" => "}"}
  @reverse Map.new(@pairs, fn {open, close} -> {close, open} end)

  @doc """
  Returns the brace beside the cursor and its matching partner, if any.

  This runs on every key in a focused field, so it looks at the cursor's line
  first and walks the rest of the text only when a brace is beside the cursor,
  and then only as far as its partner. Splitting the whole text into
  graphemes on each key made typing in a 40 KB body lag seconds behind the
  keys (Merlinex M-692).
  """
  def find(lines, {line, col}) when is_list(lines) do
    with text when is_binary(text) <- Enum.at(lines, line - 1),
         chars = String.graphemes(text),
         {brace_col, brace} <- brace_beside(chars, col),
         {:ok, match_position} <- matching_position(lines, line, chars, brace_col, brace) do
      {{line, brace_col}, match_position}
    else
      _ -> nil
    end
  end

  # The brace right of the cursor wins over the one left of it.
  defp brace_beside(chars, col) do
    right = if col >= 1, do: Enum.at(chars, col - 1)
    left = if col >= 2, do: Enum.at(chars, col - 2)

    cond do
      brace?(right) -> {col, right}
      brace?(left) -> {col - 1, left}
      true -> nil
    end
  end

  defp matching_position(lines, line, chars, brace_col, brace) when is_map_key(@pairs, brace) do
    after_brace =
      chars
      |> Enum.drop(brace_col)
      |> Enum.with_index(brace_col + 1)
      |> Enum.map(fn {char, col} -> {char, {line, col}} end)

    later_lines =
      lines
      |> Enum.drop(line)
      |> Stream.with_index(line + 1)
      |> Stream.flat_map(fn {text, n} -> positioned(text, n) end)

    walk(Stream.concat(after_brace, later_lines), brace, @pairs[brace])
  end

  defp matching_position(lines, line, chars, brace_col, brace) when is_map_key(@reverse, brace) do
    before_brace =
      chars
      |> Enum.take(brace_col - 1)
      |> Enum.with_index(1)
      |> Enum.map(fn {char, col} -> {char, {line, col}} end)
      |> Enum.reverse()

    earlier_lines =
      lines
      |> Enum.take(line - 1)
      |> Enum.with_index(1)
      |> Enum.reverse()
      |> Stream.flat_map(fn {text, n} -> text |> positioned(n) |> Enum.reverse() end)

    walk(Stream.concat(before_brace, earlier_lines), brace, @reverse[brace])
  end

  defp positioned(text, line) do
    text
    |> String.graphemes()
    |> Enum.with_index(1)
    |> Enum.map(fn {char, col} -> {char, {line, col}} end)
  end

  # `same` is the brace we start from (depth 1), `partner` closes it.
  defp walk(tokens, same, partner) do
    Enum.reduce_while(tokens, 1, fn {char, position}, depth ->
      depth =
        cond do
          char == same -> depth + 1
          char == partner -> depth - 1
          true -> depth
        end

      if depth == 0, do: {:halt, {:ok, position}}, else: {:cont, depth}
    end)
    |> case do
      {:ok, position} -> {:ok, position}
      _depth -> :error
    end
  end

  defp brace?(char), do: is_map_key(@pairs, char) or is_map_key(@reverse, char)
end
