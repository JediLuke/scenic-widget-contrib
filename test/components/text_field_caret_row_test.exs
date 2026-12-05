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

  # A host that sizes the field to its text (Merlinex's card growing with a
  # body being typed, M-60) reads how tall the drawn rows are.
  test "the report says how tall the field's rows are, wrapped rows counted" do
    # The 4 px pad above, and below the last row the half line (10 px at a
    # 20 px row) the caret check keeps there, so a field this tall never
    # scrolls (M-168).
    assert State.caret_row(field(10, [])).content_height == 10 * 20 + 10
    assert State.caret_row(field(1, [])).content_height == 20 + 10

    # One source line of 60 words wraps to many rows in a 300 px frame.
    long = field(1, text: String.duplicate("word ", 60), wrap_mode: :word)
    assert State.caret_row(long).content_height > 3 * 20 + 8
  end

  # A host sizes the field to the rows it reports (M-60). When the host
  # narrows or widens the field the text wraps again, so the field reports
  # its rows at the new width (Merlinex M-606, F-502).
  test "a focused reporting field reports again when its width changes, not its height" do
    state = field(1, text: String.duplicate("word ", 60), wrap_mode: :word, report_caret: true)
    narrower = State.new(%{field_data(1, text: String.duplicate("word ", 60), wrap_mode: :word, report_caret: true) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {200, 1000}})})
    taller = State.new(%{field_data(1, text: String.duplicate("word ", 60), wrap_mode: :word, report_caret: true) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 1200}})})

    assert State.report_caret?(state, narrower)
    assert State.caret_row(narrower).content_height > State.caret_row(state).content_height
    refute State.report_caret?(state, taller)
    refute State.report_caret?(state, state)
  end

  test "a field reports nothing unless asked and focused" do
    narrow = fn opts -> State.new(%{field_data(1, opts) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {200, 1000}})}) end

    refute State.report_caret?(field(1, []), narrow.([]))
    refute State.report_caret?(field(1, report_caret: true, focused: false), narrow.(report_caret: true, focused: false))
  end

  # A blurred reporting field still says how tall its rows are when its
  # width changes, so its host is laid out for the new wrap whichever field
  # has focus (Merlinex M-611, F-507); it never reports a caret.
  test "a blurred reporting field reports its rows, not its caret, when its width changes" do
    text = String.duplicate("word ", 60)
    blurred = fn size, opts -> State.new(%{field_data(1, [text: text, wrap_mode: :word, focused: false] ++ opts) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: size})}) end
    state = blurred.({300, 1000}, report_caret: true)

    assert State.report_rows?(state, blurred.({200, 1000}, report_caret: true))
    refute State.report_caret?(state, blurred.({200, 1000}, report_caret: true))
    refute State.report_rows?(state, blurred.({300, 1200}, report_caret: true))
    refute State.report_rows?(state, state)
    refute State.report_rows?(blurred.({300, 1000}, []), blurred.({200, 1000}, []))

    focused = field(1, text: text, wrap_mode: :word, report_caret: true)
    narrower = State.new(%{field_data(1, text: text, wrap_mode: :word, report_caret: true) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {200, 1000}})})
    refute State.report_rows?(focused, narrower)
  end

  test "a reporting field reports its rows once as it mounts, focused or not" do
    text = String.duplicate("word ", 60)
    blurred = State.new(%{field_data(1, text: text, wrap_mode: :word, focused: false, report_caret: true) | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 1000}})})

    assert State.report_rows_on_mount?(blurred)
    assert State.report_rows_on_mount?(field(1, text: text, wrap_mode: :word, report_caret: true))
    refute State.report_rows_on_mount?(field(1, text: text, wrap_mode: :word))
  end

  test "taking focus, a caret move or new text reports" do
    state = field(3, report_caret: true)

    assert State.report_caret?(field(3, report_caret: true, focused: false), state)
    assert State.report_caret?(field(3, report_caret: true, cursor: {2, 1}), state)
    assert State.report_caret?(field(4, report_caret: true), state)
  end

  defp field(lines, opts), do: State.new(field_data(lines, opts))

  defp field_data(lines, opts) do
    data = %{
      id: :body_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 1000}}),
      initial_text: Keyword.get(opts, :text, Enum.map_join(1..lines, "\n", &"line #{&1}")),
      wrap_mode: Keyword.get(opts, :wrap_mode, :none),
      initial_cursor: Keyword.get(opts, :cursor, {1, 1}),
      mode: :multi_line,
      input_mode: :direct,
      editable: true,
      focused: Keyword.get(opts, :focused, true),
      font: %{
        name: :ibm_plex_mono,
        size: 20,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    }

    if opts[:report_caret], do: Map.put(data, :report_caret, true), else: data
  end
end
