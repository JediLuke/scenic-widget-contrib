defmodule ScenicWidgets.TextField.CaretRowTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  # A host that scrolls a field taller than its own view (Merlinex's story
  # river, M-53) asks the field where its caret row is drawn (`report_caret:`)
  # and scrolls to keep it in sight.

  test "report_caret is off unless the host asks for it" do
    refute field(10, []).report_caret
    assert field(10, report_caret: true).report_caret
  end

  test "the caret row is measured from the frame's top, line by line" do
    first = State.caret_row(field(10, cursor: {1, 1}))
    fifth = State.caret_row(field(10, cursor: {5, 1}))

    assert first.height == 20
    assert fifth.y - first.y == 4 * 20
  end

  test "an arrow down moves the caret row one line lower" do
    state = field(10, cursor: {3, 1})
    {_, moved} = Reducer.process_input(state, {:key, {:key_down, 1, []}})

    assert State.caret_row(moved).y == State.caret_row(state).y + 20
  end

  test "the field's own scroll lifts the caret row" do
    state = field(10, cursor: {5, 1})
    scrolled = %{state | scroll: %{state.scroll | offset_y: 40}}

    assert State.caret_row(scrolled).y == State.caret_row(state).y - 40
  end

  defp field(lines, opts) do
    data = %{
      id: :body_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 1000}}),
      initial_text: Enum.map_join(1..lines, "\n", &"line #{&1}"),
      initial_cursor: Keyword.get(opts, :cursor, {1, 1}),
      mode: :multi_line,
      input_mode: :direct,
      editable: true,
      focused: true,
      font: %{
        name: :ibm_plex_mono,
        size: 20,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    }

    State.new(if opts[:report_caret], do: Map.put(data, :report_caret, true), else: data)
  end
end
