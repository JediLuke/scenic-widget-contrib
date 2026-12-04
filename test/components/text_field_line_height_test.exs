defmodule ScenicWidgets.TextField.LineHeightTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  # A host whose text reads elsewhere with leading (Merlinex's card body: view
  # mode draws a line every 22 px, M-168) gives the field the same pitch with
  # `line_height:`, so the text does not jump when the card turns editable.
  # Without the option a row is as tall as the font, as before.

  test "without the option a row is as tall as the font" do
    state = field(5, [])
    assert State.line_height(state) == 20
    assert State.caret_row(state).height == 20
  end

  test "rows are line_height apart, from the first row down" do
    first = State.caret_row(field(5, line_height: 30, cursor: {1, 1}))
    fourth = State.caret_row(field(5, line_height: 30, cursor: {4, 1}))

    assert first.height == 30
    assert fourth.y - first.y == 3 * 30
  end

  test "an arrow down moves the caret one line_height lower" do
    state = field(5, line_height: 30, cursor: {2, 1})
    {_, moved} = Reducer.process_input(state, {:key, {:key_down, 1, []}})

    assert State.caret_row(moved).y == State.caret_row(state).y + 30
  end

  test "the field's height counts rows at line_height" do
    # Half a 30 px row (15 px) under the last row: what the caret check keeps.
    assert State.caret_row(field(5, line_height: 30)).content_height == 5 * 30 + 15
    assert field(5, line_height: 30).scroll.content_height > field(5, []).scroll.content_height
  end

  test "a field as tall as it reports, caret on its last row, does not scroll" do
    state = field(5, line_height: 30, cursor: {5, 1})
    %{content_height: h} = State.caret_row(state)
    sized = %{state | frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, h}})}
    sized = %{sized | scroll: %{sized.scroll | viewport_height: h}}

    assert State.ensure_cursor_visible(sized).scroll.offset_y == 0
  end

  test "a press lands on the row drawn at that height" do
    state = field(5, line_height: 30)
    # Row 3 is drawn from y 64 to 94 (4 px top offset); its middle is ~79.
    assert {3, _} = State.click_to_cursor(state, {20, 79})
    # The same press in a field without the option is on row 4 (20 px rows).
    assert {4, _} = State.click_to_cursor(field(5, []), {20, 79})
  end

  test "a line_height that is not a whole number of pixels crashes" do
    # It used to be drawn at the font size without a word (review of M-168).
    assert_raise CaseClauseError, fn -> field(5, line_height: 22.5) end
    assert_raise CaseClauseError, fn -> field(5, line_height: nil) end
    assert_raise CaseClauseError, fn -> field(5, line_height: 0) end
  end

  defp field(lines, opts) do
    data = %{
      id: :body_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 1000}}),
      initial_text: Enum.map_join(1..lines, "\n", &"line #{&1}"),
      wrap_mode: :none,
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

    data
    |> then(&if(Keyword.has_key?(opts, :line_height), do: Map.put(&1, :line_height, opts[:line_height]), else: &1))
    |> State.new()
  end
end
