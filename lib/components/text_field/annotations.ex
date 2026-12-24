defmodule ScenicWidgets.TextField.Annotations do
  @moduledoc """
  A column of short notes beside the text, each about a run of lines: data a host
  supplies and a `TextField` draws left of its line numbers. Who last changed
  each line is one use.

      %{
        line_count: n,                 # the document these were computed for
        columns: 24,                   # room for so many (small) characters
        runs: [{first, last, key}],    # in order, not overlapping
        notes: %{key => %{text: "…",   # at most `columns` long
                          tone: :text | :strong | :dim,
                          tip: ["…"]}},  # more, for a pointer that rests on it
        edited: key | nil,             # what a line becomes when it is typed in
        buffer_id: id                  # optional: the document shown must be it
      }

  A note is drawn at the first line of its run, and again every 20
  lines of a long one.

  Like decorations they are kept by line number, move with every edit until the
  host has computed them anew, and are refused for a text with another number of
  lines than the one shown.
  """

  alias ScenicWidgets.TextField.Folding

  @type key :: term()
  @type note :: %{text: String.t(), tone: :text | :strong | :dim, tip: [String.t()]}
  @type t :: %{
          line_count: pos_integer(),
          columns: pos_integer(),
          runs: [{pos_integer(), pos_integer(), key()}],
          notes: %{key() => note()},
          edited: key() | nil
        }

  @again 20

  @doc "The host's payload, checked for its shape. A malformed one crashes."
  @spec new(map() | nil) :: t() | nil
  def new(nil), do: nil

  def new(%{line_count: count, columns: columns, runs: runs, notes: %{} = notes, edited: edited})
      when is_integer(count) and count > 0 and is_integer(columns) and columns > 0 and
             is_list(runs),
      do: %{line_count: count, columns: columns, runs: runs, notes: notes, edited: edited}

  @doc "Were these computed for a document with as many lines as `lines`?"
  def fits?(%{line_count: line_count}, lines), do: line_count == length(lines)

  @doc "The key of the run that `line` is in, or nil."
  @spec at(t() | nil, pos_integer()) :: key() | nil
  def at(nil, _line), do: nil

  def at(%{runs: runs}, line) do
    Enum.find_value(runs, fn {first, last, key} -> if line in first..last//1, do: key end)
  end

  @doc """
  What to draw for `lines`, which are in order: `{line, key, new?, said?}` for
  each that is in a run. `new?` where it is another run than the line's before
  it, `said?` where the note itself is drawn.
  """
  def drawn(%{runs: runs}, lines), do: drawn(runs, lines, nil, [])

  defp drawn([{_first, last, _key} | runs], [line | _] = lines, before, acc) when line > last,
    do: drawn(runs, lines, before, acc)

  defp drawn([{first, _last, key} | _] = runs, [line | lines], before, acc) when line >= first do
    new? = first != before
    said? = new? or rem(line - first, @again) == 0
    drawn(runs, lines, first, [{line, key, new?, said?} | acc])
  end

  defp drawn([_ | _] = runs, [_line | lines], before, acc), do: drawn(runs, lines, before, acc)
  defp drawn(_runs, _lines, _before, acc), do: Enum.reverse(acc)

  @doc """
  The notes moved with their lines through an edit, until the host sends a fresh
  set: every line that was typed in is `edited`.
  """
  @spec shift_after_edit(t() | nil, [String.t()], [String.t()]) :: t() | nil
  def shift_after_edit(nil, _old_lines, _new_lines), do: nil
  def shift_after_edit(annotations, lines, lines), do: annotations

  def shift_after_edit(%{} = annotations, old_lines, new_lines) do
    {prefix, edit_end, delta} = Folding.edited_span(old_lines, new_lines)

    above =
      for {first, last, key} <- annotations.runs,
          first <= prefix,
          do: {first, min(last, prefix), key}

    below =
      for {first, last, key} <- annotations.runs,
          last > edit_end,
          do: {max(first, edit_end + 1) + delta, last + delta, key}

    typed =
      if edit_end + delta > prefix and annotations.edited != nil,
        do: [{prefix + 1, edit_end + delta, annotations.edited}],
        else: []

    %{
      annotations
      | line_count: annotations.line_count + delta,
        runs: joined(above ++ typed ++ below)
    }
  end

  @doc "The lines of a tip, each folded at a space into rows of at most `room` characters."
  @spec fold([String.t()], pos_integer()) :: [String.t()]
  def fold(lines, room), do: Enum.flat_map(lines, &fold_line(&1, room, []))

  defp fold_line(line, room, rows) do
    if String.length(line) <= room do
      Enum.reverse([line | rows])
    else
      # A space just past the room ends a row that fills it.
      {row, _rest} = String.split_at(line, room + 1)

      at =
        case :binary.matches(row, " ") do
          [_ | _] = spaces when spaces != [{0, 1}] -> spaces |> List.last() |> elem(0)
          _none -> line |> String.slice(0, room) |> byte_size()
        end

      <<row::binary-size(^at), rest::binary>> = line
      fold_line(String.trim_leading(rest, " "), room, [row | rows])
    end
  end

  defp joined(runs) do
    runs
    |> Enum.reduce([], fn
      {first, last, key}, [{start, before, key} | rest] when before + 1 == first ->
        [{start, last, key} | rest]

      run, acc ->
        [run | acc]
    end)
    |> Enum.reverse()
  end
end
