defmodule ScenicWidgets.TextField.Folding do
  @moduledoc "Pure indentation-fold calculations used by TextField view state."

  @type folds :: MapSet.t(pos_integer())

  # A blank line is never a header, as in `foldable_lines/1`: a fold stored on
  # one draws nothing, yet Up/Down stepped over it (QA B-314).
  def foldable?(lines, line) do
    with current when is_binary(current) <- Enum.at(lines, line - 1),
         false <- String.trim(current) == "",
         {_next_line, next} <- next_nonblank(lines, line + 1) do
      indent(next) > indent(current)
    else
      _ -> false
    end
  end

  def toggle(lines, folds, line) do
    cond do
      MapSet.member?(folds, line) -> MapSet.delete(folds, line)
      foldable?(lines, line) -> MapSet.put(folds, line)
      true -> folds
    end
  end

  def unfold_all, do: MapSet.new()

  def fold_to_level(lines, level) when level in 1..5 do
    lines
    |> foldable_lines_with_levels()
    |> Enum.reduce(MapSet.new(), fn {line, fold_level}, acc ->
      if fold_level == level, do: MapSet.put(acc, line), else: acc
    end)
  end

  @doc "Return all indentation-fold headers in one linear pass."
  def foldable_lines(lines) do
    lines
    |> foldable_lines_with_levels()
    |> MapSet.new(&elem(&1, 0))
  end

  @doc "Return `{source_line, text, folded_child_count}` visible rows."
  def projection(lines, folds) do
    if MapSet.size(folds) == 0,
      do: lines |> Enum.with_index(1) |> Enum.map(fn {text, line} -> {line, text, 0} end),
      else: folded_projection(lines, folds)
  end

  # Only a folded header hides lines, so the scan for headers is skipped when
  # nothing is folded (it reads every line: ~40 ms per keystroke at 100k lines).
  defp folded_projection(lines, folds) do
    foldable = foldable_lines(lines)

    lines
    |> Enum.with_index(1)
    |> do_projection(folds, foldable, [])
    |> Enum.reverse()
  end

  def expand_to_line(lines, folds, target) do
    Enum.reduce(folds, folds, fn header, acc ->
      if target in hidden_range(lines, header), do: MapSet.delete(acc, header), else: acc
    end)
  end

  @doc """
  The header of the innermost block that contains `line`: the line itself
  when it is a header (or blank), else the nearest line above it that is
  indented less. Toggle Fold folds "the block containing the cursor" from
  anywhere in its body (QA B-191).
  """
  def enclosing_header(lines, folds, line) do
    text = Enum.at(lines, line - 1, "")

    if MapSet.member?(folds, line) or foldable?(lines, line) or String.trim(text) == "" do
      line
    else
      level = indent(text)

      lines
      |> Enum.take(line - 1)
      |> Enum.with_index(1)
      |> Enum.reverse()
      |> Enum.find_value(line, fn {above, n} ->
        if String.trim(above) != "" and indent(above) < level, do: n
      end)
    end
  end

  @doc "The outermost fold header that hides `line`, or nil when the line is drawn (QA B-189)."
  def hiding_header(lines, folds, line) do
    folds |> Enum.sort() |> Enum.find(&(line in hidden_range(lines, &1)))
  end

  def reconcile_after_edit(folds, old_lines, new_lines) do
    if length(old_lines) == length(new_lines), do: folds, else: MapSet.new()
  end

  @doc """
  Folds that follow their blocks through an edit that added or removed lines
  (QA B-179). The edit is the span between the lines the two versions share
  at the start and at the end: a fold above it stays, one below it moves by
  the line-count change, and one whose header line was itself edited goes.
  """
  def shift_after_edit(folds, old_lines, new_lines) do
    {prefix, edit_end, delta} = edited_span(old_lines, new_lines)

    for header <- folds,
        header <= prefix or header > edit_end,
        into: MapSet.new(),
        do: if(header <= prefix, do: header, else: header + delta)
  end

  @doc """
  What an edit touched, as `{prefix, edit_end, delta}`. The first `prefix`
  lines are the same in both versions; the old lines `prefix + 1..edit_end`
  were edited; every old line after `edit_end` moved by `delta`. The range is
  empty when lines were only inserted.
  """
  def edited_span(old_lines, new_lines) do
    old_count = length(old_lines)
    new_count = length(new_lines)
    prefix = common_prefix(old_lines, new_lines, 0)

    suffix =
      min(
        common_prefix(Enum.reverse(old_lines), Enum.reverse(new_lines), 0),
        min(old_count, new_count) - prefix
      )

    {prefix, old_count - suffix, new_count - old_count}
  end

  defp common_prefix([same | old_rest], [same | new_rest], count),
    do: common_prefix(old_rest, new_rest, count + 1)

  defp common_prefix(_old, _new, count), do: count

  defp do_projection([], _folds, _foldable, acc), do: acc

  defp do_projection([{text, line} | rest], folds, foldable, acc) do
    if MapSet.member?(folds, line) and MapSet.member?(foldable, line) do
      {remaining, hidden_count} = skip_folded_children(rest, indent(text), 0)
      do_projection(remaining, folds, foldable, [{line, text, hidden_count} | acc])
    else
      do_projection(rest, folds, foldable, [{line, text, 0} | acc])
    end
  end

  defp skip_folded_children([], _base_indent, count), do: {[], count}

  defp skip_folded_children([{text, _line} | rest] = remaining, base_indent, count) do
    if String.trim(text) == "" or indent(text) > base_indent do
      skip_folded_children(rest, base_indent, count + 1)
    else
      {remaining, count}
    end
  end

  defp hidden_range(lines, header) do
    base = lines |> Enum.at(header - 1, "") |> indent()

    last =
      (header + 1)..length(lines)
      |> Enum.reduce_while(header, fn line, previous ->
        text = Enum.at(lines, line - 1, "")

        if String.trim(text) == "" or indent(text) > base,
          do: {:cont, line},
          else: {:halt, previous}
      end)

    if last > header, do: (header + 1)..last, else: []
  end

  defp next_nonblank(lines, line) do
    if line > length(lines) do
      nil
    else
      line..length(lines)
      |> Enum.find_value(fn n ->
        text = Enum.at(lines, n - 1, "")
        if String.trim(text) != "", do: {n, text}
      end)
    end
  end

  # Fold level is structural depth, not a division of indentation columns.
  # A single nesting step may be two spaces, four spaces, or one tab; all are
  # Level 2 beneath a Level 1 header. Dividing columns by two made tab-indented
  # files appear one level deeper than they really were.
  defp foldable_lines_with_levels(lines) do
    nonblank =
      lines
      |> Enum.with_index(1)
      |> Enum.reject(fn {text, _line} -> String.trim(text) == "" end)
      |> Enum.map(fn {text, line} -> {line, indent(text)} end)

    nonblank
    |> Enum.zip(Enum.drop(nonblank, 1) ++ [nil])
    |> Enum.reduce({[], []}, fn {{line, current_indent}, next}, {headers, ancestors} ->
      ancestors = Enum.take_while(ancestors, &(&1 < current_indent)) ++ [current_indent]
      level = length(ancestors)

      headers =
        case next do
          {_next_line, next_indent} when next_indent > current_indent ->
            [{line, level} | headers]

          _ ->
            headers
        end

      {headers, ancestors}
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp indent(text) do
    text
    |> String.to_charlist()
    |> Enum.reduce_while(0, fn
      ?\s, n -> {:cont, n + 1}
      ?\t, n -> {:cont, n + 4}
      _, n -> {:halt, n}
    end)
  end
end
