defmodule ScenicWidgets.TextField.ClickBelowTextTest do
  @moduledoc """
  Where a press puts the caret when it falls below the text.

  A multi-line box is usually far taller than its text, so the commonest way
  into it with a mouse is a press in the empty part under the last line. That
  press read the row under it as "" and put the caret at column 1 of the last
  row, so the next keystrokes were spliced in front of the last line (TodoMe
  T-13, T-24). In a single-line field whose box is taller than its font, a
  press in the lower half did the same to the one row (TodoMe T-25).
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.State

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, opts \\ []) do
    {w, h} = Keyword.get(opts, :size, {400, 470})
    size = Keyword.get(opts, :font_size, 16)

    State.new(%{
      id: :field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {w, h}}),
      initial_text: text,
      mode: Keyword.get(opts, :mode, :multi_line),
      focused: true,
      font: %{name: :ibm_plex_mono, size: size, path: @font_path}
    })
  end

  describe "a multi-line box, pressed below its last line" do
    test "puts the caret at the end of the text, right of the last line" do
      state = field("first line\nsecond")
      assert State.click_to_cursor(state, {300, 400}) == {2, 7}
    end

    test "puts the caret at the end of the text, left of the last line's end" do
      state = field("first line\nsecond")
      assert State.click_to_cursor(state, {15, 400}) == {2, 7}
    end

    test "puts the caret at the end of a last line that wraps, not at its last row's start" do
      text = "one two three four five six seven eight nine ten eleven twelve"
      state = field(text, size: {160, 470})

      assert ScenicWidgets.TextField.Renderer.display_row_count(state) > 1,
             "the line must wrap for this test to mean anything"

      assert State.click_to_cursor(state, {15, 400}) == {1, String.length(text) + 1}
    end

    test "with one line of text, lands after it" do
      state = field("Water the plants")
      assert State.click_to_cursor(state, {20, 300}) == {1, 17}
    end
  end

  describe "what already worked still does" do
    test "a press on a line lands where it was pressed" do
      state = field("first line\nsecond")
      # Row 2 spans y 20..36 (16 px rows, 4 px down); 'se|cond' sits at x ≈ 10 + 2 × 9.6.
      assert {2, col} = State.click_to_cursor(state, {30, 26})
      assert col in 2..4
    end

    test "a press right of a line's end lands at that line's end" do
      state = field("first line\nsecond")
      assert State.click_to_cursor(state, {350, 10}) == {1, 11}
    end

    test "a press in an empty box types from the start" do
      state = field("")
      assert State.click_to_cursor(state, {200, 300}) == {1, 1}
    end
  end

  describe "a single-line field taller than its font" do
    test "a press in its lower half lands at the column under it, not at column 1" do
      # The pane's subtask field: 12 px text in a ~30 px box.
      state = field("buy washers", mode: :single_line, size: {300, 30}, font_size: 12)
      assert {1, col} = State.click_to_cursor(state, {60, 24})
      assert col in 6..9, "x=60 is inside 'buy washers' at 7.2 px a character, got #{col}"
    end

    test "a press in its upper half still lands at the column under it" do
      state = field("buy washers", mode: :single_line, size: {300, 30}, font_size: 12)
      assert {1, col} = State.click_to_cursor(state, {60, 6})
      assert col in 6..9
    end
  end
end
