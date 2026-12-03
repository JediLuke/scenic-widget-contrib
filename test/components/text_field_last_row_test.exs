defmodule ScenicWidgets.TextField.LastRowTest do
  # A multi-line field scrolled to its caret on the last row draws that row
  # whole (Merlinex M-488, F-393): the baseline of row n is at n * line
  # height, so scrolling until the row's top + one line height meets the
  # frame's bottom put the baseline on the edge and cut the descenders
  # ("qa" read "aa", "TAILQ" read "TAILO") and the caret block's last 4 px.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @size 14
  @height 80

  test "the caret's row at the end of a long text keeps room below its baseline" do
    state = at_end(40)
    {row, _} = ScenicWidgets.TextField.Renderer.source_to_display_cursor(state, state.cursor)
    baseline = row * @size - state.scroll.offset_y

    # Descenders reach about 0.3 em below the baseline; the caret block
    # ((row - 1) * lh + 4, one line high) ends 4 px below it.
    assert baseline + 4 <= @height
    assert baseline + Float.ceil(@size * 0.3) <= @height
  end

  test "typing to the end scrolls exactly as far as the scrollbar's end" do
    state = at_end(40)
    assert state.scroll.offset_y == state.scroll.content_height - state.scroll.viewport_height
  end

  test "a text that fits is not scrolled" do
    assert at_end(3).scroll.offset_y == 0
  end

  test "a caret above the view scrolls up to its row's top" do
    state = at_end(40)
    up = %{state | cursor: {2, 1}} |> State.ensure_cursor_visible()
    assert up.scroll.offset_y == @size
  end

  test "a one-line field is never scrolled down for the padding" do
    state =
      State.new(%{
        id: :one,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 18}}),
        mode: :single_line,
        input_mode: :direct,
        initial_text: "query",
        focused: true,
        font: font()
      })

    shown = %{state | cursor: {1, 6}} |> Reducer.update_scroll_content_size() |> State.ensure_cursor_visible()
    assert shown.scroll.offset_y == 0
  end

  defp at_end(lines) do
    text = Enum.map_join(1..lines, "\n", &"qa line #{&1}")

    state =
      State.new(%{
        id: :body,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, @height}}),
        mode: :multi_line,
        input_mode: :direct,
        wrap_mode: :word,
        initial_text: text,
        focused: true,
        font: font()
      })

    %{state | cursor: {lines, String.length("qa line #{lines}") + 1}}
    |> Reducer.update_scroll_content_size()
    |> State.ensure_cursor_visible()
  end

  defp font do
    %{
      name: :ibm_plex_mono,
      size: @size,
      path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
    }
  end
end
