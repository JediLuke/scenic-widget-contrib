defmodule ScenicWidgets.TextField.ResizeTest do
  # A width change re-fits the sideways scroll to the caret (TodoMe F-046):
  # carried over from a wider field, the old offset showed a slice from the
  # middle of the text with the caret out of view.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @text "the plumber about the leaking"

  test "a narrower field scrolls just far enough to show the caret at its end" do
    wide = typed_at_end(260)
    narrow = resize(wide, 120)

    assert caret_shown?(narrow)
    assert narrow.scroll.offset_x == caret_right(narrow) - 120 + 10
    assert narrow.horizontal_scroll_offset == -narrow.scroll.offset_x
  end

  test "carrying the old offset over is what hid the caret" do
    wide = typed_at_end(260)
    assert wide.scroll.offset_x > 0
    refute caret_shown?(resize_without_refit(wide, 120))
  end

  test "a wider field draws the text from its start once it all fits" do
    narrow = resize(typed_at_end(260), 120)
    assert resize(narrow, 400).scroll.offset_x == 0
  end

  test "a wider field that still cannot hold it all keeps the caret at the right edge" do
    narrow = resize(typed_at_end(260), 120)
    middle = resize(narrow, 200)

    assert caret_shown?(middle)
    assert middle.scroll.offset_x == caret_right(middle) - 200 + 10
  end

  test "a caret mid-text stays in view and the start shows when it fits" do
    state = %{typed_at_end(260) | cursor: {1, 5}} |> State.ensure_cursor_visible()
    narrow = resize(state, 120)

    assert caret_shown?(narrow)
    assert narrow.scroll.offset_x == 0
  end

  test "a caret scrolled out of view by hand is left where it is" do
    state = typed_at_end(260)
    scrolled = %{state | scroll: %{state.scroll | offset_x: 0}, horizontal_scroll_offset: 0}
    refute caret_shown?(scrolled)

    assert resize(scrolled, 120).scroll.offset_x == 0
  end

  test "a change of height alone moves nothing" do
    state = typed_at_end(120)
    taller = resize(state, 120, 80)
    assert taller.scroll.offset_x == state.scroll.offset_x
  end

  defp typed_at_end(width) do
    state =
      State.new(%{
        id: :search,
        frame: frame(width, 40),
        # As TodoMe's search field: one line, never wrapped.
        mode: :single_line,
        input_mode: :direct,
        initial_text: @text,
        focused: true,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })

    %{state | cursor: {1, String.length(@text) + 1}}
    |> Reducer.update_scroll_content_size()
    |> State.ensure_cursor_visible()
  end

  # What `handle_put({:update_settings, %{frame: …}})` does to the state.
  defp resize(state, width, height \\ 40),
    do: State.refit_caret_after_resize(state, resize_without_refit(state, width, height))

  defp resize_without_refit(state, width, height \\ 40) do
    %{state | frame: frame(width, height)}
    |> State.recalculate_scroll_viewport()
    |> Reducer.update_scroll_content_size()
  end

  defp frame(w, h), do: Widgex.Frame.new(%{pin: {0, 0}, size: {w, h}})

  defp caret_right(%State{cursor: {1, col}} = state),
    do: State.string_width(state, String.slice(@text, 0, col - 1)) + State.text_x_offset(state)

  defp caret_shown?(%State{cursor: {1, col}} = state) do
    x = State.string_width(state, String.slice(@text, 0, col - 1))

    x >= state.scroll.offset_x and
      caret_right(state) <= state.scroll.offset_x + state.frame.size.width - 10
  end
end
