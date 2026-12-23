defmodule ScenicWidgets.TextField.Decorations do
  @moduledoc """
  Row decorations: data a host supplies and a `TextField` draws around its
  text, knowing nothing more about it. A side-by-side comparison is one use.

      %{
        line_count: n,                     # the document these were computed for
        fill:    %{source_line => rows},   # blank rows before that line;
                                           # key line_count + 1 = after the last
        line_bg: %{source_line => kind},
        ranges:  %{source_line => [{from, to_exclusive, kind}]},  # 0-based graphemes
        marks:   %{source_line => string}  # one character in the gutter
      }

  All five keys are required. `kind` is any atom; the host says how each one
  looks through the field's `decoration_styles`.

  `fill` is counted in display rows, which is the same as source lines only
  while the field does not wrap.

  ## Staleness

  Decorations are keyed by line number, so what can put them on the wrong row
  is a line added or removed. The field sees every such edit before the host
  can compute anew, and moves the set it holds with the edit
  (`shift_after_edit/3`). A payload computed for another number of lines than
  the text shown is refused (`fits?/2`): the shifted set is closer to right,
  and one that fits is on its way.
  """

  alias ScenicWidgets.TextField.Folding

  @type kind :: atom()
  @type t :: %{
          line_count: pos_integer(),
          fill: %{pos_integer() => non_neg_integer()},
          line_bg: %{pos_integer() => kind()},
          ranges: %{pos_integer() => [{non_neg_integer(), non_neg_integer(), kind()}]},
          marks: %{pos_integer() => String.t()}
        }

  # An edit that adds or removes more lines than this (a paste, a reload)
  # leaves nothing worth moving.
  @max_shift 200

  @doc "The host's payload, checked for its shape. A malformed one crashes."
  @spec new(map() | nil) :: t() | nil
  def new(nil), do: nil

  def new(%{
        line_count: line_count,
        fill: %{} = fill,
        line_bg: %{} = line_bg,
        ranges: %{} = ranges,
        marks: %{} = marks
      })
      when is_integer(line_count) and line_count > 0,
      do: %{line_count: line_count, fill: fill, line_bg: line_bg, ranges: ranges, marks: marks}

  @doc "Were these computed for a document with as many lines as `lines`?"
  @spec fits?(t(), [String.t()]) :: boolean()
  def fits?(%{line_count: line_count}, lines), do: line_count == length(lines)

  @doc "The part of the decorations the display projection depends on."
  @spec fill(t() | nil) :: map()
  def fill(nil), do: %{}
  def fill(%{fill: fill}), do: fill

  @doc "Whether there are any filler rows."
  @spec any_fill?(t() | nil) :: boolean()
  def any_fill?(decorations), do: map_size(fill(decorations)) > 0

  @doc """
  The decorations moved with their lines through an edit, until the host sends
  a fresh set. The rule is the one folds follow (`Folding.edited_span/2`):
  above the edited lines nothing moves, below them every key moves by the
  change in line count, and the lines edited away take theirs with them.

  Two things keep the screen still that a fold has no need of:

  - The first edited line keeps its background and mark while it exists. Enter
    in the middle of a coloured line leaves its first half coloured.
  - The filler above the first edited line stays, whatever became of the line:
    it sits before the edit, not in it.

  Ranges on an edited line always go: their columns describe text that has
  changed. More than #{@max_shift} lines added or removed drops the lot (nil).
  """
  @spec shift_after_edit(t() | nil, [String.t()], [String.t()]) :: t() | nil
  def shift_after_edit(nil, _old_lines, _new_lines), do: nil
  def shift_after_edit(decorations, lines, lines), do: decorations

  def shift_after_edit(%{} = decorations, old_lines, new_lines) do
    {prefix, edit_end, delta} = Folding.edited_span(old_lines, new_lines)

    if abs(delta) > @max_shift do
      nil
    else
      first_edited = prefix + 1
      survives? = edit_end + delta > prefix
      in_place? = delta == 0

      move = fn map, keep? ->
        for {line, value} <- map, line <= prefix or line > edit_end or keep?.(line) do
          {if(line > edit_end, do: line + delta, else: line), value}
        end
      end

      keep_line? = &(in_place? or (survives? and &1 == first_edited))

      %{
        line_count: decorations.line_count + delta,
        # Filler above a deleted block and filler below it can meet.
        fill:
          decorations.fill
          |> move.(&(in_place? or &1 == first_edited))
          |> Enum.reduce(%{}, fn {line, rows}, acc ->
            Map.update(acc, line, rows, &(&1 + rows))
          end),
        line_bg: decorations.line_bg |> move.(keep_line?) |> Map.new(),
        marks: decorations.marks |> move.(keep_line?) |> Map.new(),
        ranges: decorations.ranges |> move.(fn _line -> false end) |> Map.new()
      }
    end
  end
end
