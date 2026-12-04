defmodule ScenicWidgets.TextField.ThumbDragTest do
  # A drag of the scrollbar thumb is measured against the thumb as it is
  # drawn (ScrollState's thumb, 30 at the least, scaled to the track). It was
  # measured against ScrollController's 20 px thumb, so in a body of some
  # thousands of lines the drawn thumb reached the end of its track while the
  # text was still short of its last lines (Merlinex M-580; SideNav and
  # SearchPane had the same bug, M-39).
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}
  alias Widgex.Scroll.ScrollState

  @lines 5_000

  test "dragging the drawn thumb to the end of its track shows the last line" do
    state = long_field()
    {top, travel, _thumb} = drawn_thumb(state)
    assert ScrollState.max_offset_y(state.scroll) > 0

    dragged = drag(state, top + 5, top + 5 + travel)

    assert dragged.scroll.offset_y == ScrollState.max_offset_y(state.scroll)
  end

  test "the grabbed point stays under the pointer midway" do
    state = long_field()
    {top, travel, _thumb} = drawn_thumb(state)

    dragged = drag(state, top + 5, top + 5 + travel / 2)

    assert_in_delta dragged.scroll.offset_y, ScrollState.max_offset_y(state.scroll) / 2, 0.5
  end

  test "a drag back to the top of the track shows the first line" do
    state = long_field()
    {top, travel, _thumb} = drawn_thumb(state)
    at_end = drag(state, top + 5, top + 5 + travel)
    {end_top, _travel, _thumb} = drawn_thumb(at_end)

    assert drag(at_end, end_top + 5, end_top + 5 - travel).scroll.offset_y == 0
  end

  defp long_field do
    State.new(%{
      id: :body,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 300}}),
      mode: :multi_line,
      input_mode: :direct,
      initial_text: Enum.map_join(1..@lines, "\n", &"line #{&1}"),
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> Reducer.update_scroll_content_size()
  end

  # The vertical thumb as the renderer draws it: its top on screen, how far it
  # can travel, and its length.
  defp drawn_thumb(state) do
    {track_top, track, _content, viewport} = State.scrollbar_track_info(state, :y)
    {pos, size} = ScrollState.scrollbar_thumb(state.scroll, :y)
    scale = track / viewport
    {track_top + pos * scale, track - size * scale, size * scale}
  end

  defp drag(state, from_y, to_y) do
    {track_x, _} = thumb_x(state)
    {:noop, pressed} = Reducer.process_input(state, {:cursor_button, {:btn_left, 1, [], {track_x, from_y}}})
    assert pressed.scrollbar_drag == :y
    {:noop, moved} = Reducer.process_input(pressed, {:cursor_pos, {track_x, to_y}})
    {:noop, released} = Reducer.process_input(moved, {:cursor_button, {:btn_left, 0, [], {track_x, to_y}}})
    released
  end

  defp thumb_x(state), do: {state.frame.size.width - 6, nil}
end
