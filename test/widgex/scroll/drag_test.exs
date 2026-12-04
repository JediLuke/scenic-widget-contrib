defmodule Widgex.Scroll.DragTest do
  @moduledoc """
  A scrollbar thumb dragged by the pointer moves as it is drawn: the point
  grabbed stays under the pointer, so a drag that takes the drawn thumb to
  the end of its track shows the end of the content (Merlinex M-39, F-019:
  the SideNav's thumb reached the bottom with two rows still below).
  """
  use ExUnit.Case, async: true

  alias Widgex.Scroll.{Drag, ScrollState}

  # The Merlinex sidebar at 2,500 tidbits: a 1,260 px tall frame over 80,768 px
  # of rows. The drawn thumb is ScrollState's (30 px at least, scaled to the
  # track), not ScrollController's 20.
  defp state(offset \\ 0) do
    frame = Widgex.Frame.new(%{pin: {0, 40}, size: {220, 1260}})
    scroll = %{ScrollState.new(frame, content_height: 80_768) | offset_y: offset}

    %{
      frame: frame,
      scroll: scroll,
      scrollbar_drag: nil,
      scrollbar_drag_start: nil,
      scrollbar_drag_offset: nil
    }
  end

  # The drawn thumb's top and height along the track, as ScrollRenderer
  # draws it (the track is inset 2 px at both ends).
  defp drawn_thumb(state) do
    track = state.frame.size.height - 4
    {pos, size} = ScrollState.scrollbar_thumb(state.scroll, :y)
    scale = track / state.scroll.viewport_height
    {pos * scale, size * scale, track}
  end

  test "dragging the drawn thumb to the end of its track reaches the end of the content" do
    state = state()
    {top, height, track} = drawn_thumb(state)
    grab = 18
    press = {210, 2 + top + grab}
    # The grabbed point sits where it would with the thumb at the track's end.
    release = {210, 2 + (track - height) + grab}

    state = state |> Drag.start(:y, press) |> Drag.move(state.frame, release)

    assert state.scroll.offset_y == ScrollState.max_offset_y(state.scroll)
  end

  test "the grabbed point stays under the pointer midway" do
    state = state()
    {top, height, track} = drawn_thumb(state)
    press = {210, 2 + top + 10}
    pointer = {210, 2 + top + 10 + (track - height) / 2}

    moved = state |> Drag.start(:y, press) |> Drag.move(state.frame, pointer)
    {new_top, _height, _track} = drawn_thumb(moved)

    assert_in_delta new_top, (track - height) / 2, 0.5
  end
end
