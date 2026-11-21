defmodule ScenicWidgets.TextField.CursorOnScreenTest do
  use ExUnit.Case, async: true
  alias ScenicWidgets.TextField.{Reducer, Renderer, State}
  alias Widgex.Frame

  # B-125: turning word wrap on adds a row per long line above the caret. A
  # caret that sat on the last visible row ends up below the view, and the
  # settings path must notice (cursor_on_screen?) and bring it back.
  test "a wrap reflow pushes a visible caret off screen; ensure_cursor_visible brings it back" do
    long = String.duplicate("a long line that has to wrap ", 8)
    lines = for i <- 1..30, do: if(rem(i, 3) == 0, do: long, else: "short #{i}")

    state =
      State.new(%{
        id: :editor,
        frame: Frame.new(%{pin: {0, 0}, size: {400, 300}}),
        initial_text: Enum.join(lines, "\n"),
        wrap_mode: :none,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      |> Map.put(:cursor, {30, 1})
      |> Reducer.update_scroll_content_size()
      |> Renderer.prepare_display_cache()
      |> State.ensure_cursor_visible()

    assert State.cursor_on_screen?(state)

    wrapped =
      %{state | wrap_mode: :word}
      |> Reducer.update_scroll_content_size()
      |> Renderer.prepare_display_cache()

    refute State.cursor_on_screen?(wrapped)
    assert State.cursor_on_screen?(State.ensure_cursor_visible(wrapped))
  end

  # QA B-254: a search jump far along a long line showed only the caret, 10 px
  # from the right edge, the match itself past it. The whole match is shown,
  # and the view never scrolls past the line's end.
  test "reveal_cursor_centered shows the whole match on a long line, not past its end" do
    words = Enum.map_join(1..300, "  ", &"word#{String.pad_leading("#{&1}", 4, "0")}")

    state =
      State.new(%{
        id: :editor,
        frame: Frame.new(%{pin: {0, 0}, size: {400, 300}}),
        initial_text: "above\n" <> words <> "\nbelow",
        wrap_mode: :none,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      |> Reducer.update_scroll_content_size()
      |> Renderer.prepare_display_cache()
      |> Map.merge(%{
        cursor: {2, 2981},
        search_matches: [{2, 2981, "word0299"}],
        search_current_index: 0
      })
      |> State.reveal_cursor_centered()

    view_w = 400 - State.text_x_offset(state) - 10
    line = Enum.at(state.lines, 1)
    match_left = State.string_width(state, String.slice(line, 0, 2980))
    match_right = match_left + State.string_width(state, "word0299")

    assert match_left >= state.scroll.offset_x
    assert match_right <= state.scroll.offset_x + view_w
    assert state.scroll.offset_x <= State.string_width(state, line) + 40 - view_w
  end

  # B-254's leftover: centring the match's START cut off a match longer than
  # half the view. The whole match is centred; one wider than the view shows
  # its start.
  test "reveal_cursor_centered shows a match longer than half the view whole" do
    words = Enum.map_join(1..300, "  ", &"word#{String.pad_leading("#{&1}", 4, "0")}")
    long = "word0200  word0201  word0202"
    wider = Enum.map_join(200..204, "  ", &"word#{String.pad_leading("#{&1}", 4, "0")}")

    base =
      State.new(%{
        id: :editor,
        frame: Frame.new(%{pin: {0, 0}, size: {400, 300}}),
        initial_text: "above\n" <> words <> "\nbelow",
        wrap_mode: :none,
        font: %{
          name: :ibm_plex_mono,
          size: 16,
          path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
        }
      })
      |> Reducer.update_scroll_content_size()
      |> Renderer.prepare_display_cache()

    view_w = 400 - State.text_x_offset(base) - 10
    line = Enum.at(base.lines, 1)
    match_left = State.string_width(base, String.slice(line, 0, 1990))

    jump = fn text ->
      base
      |> Map.merge(%{
        cursor: {2, 1991},
        search_matches: [{2, 1991, text}],
        search_current_index: 0
      })
      |> State.reveal_cursor_centered()
    end

    state = jump.(long)
    assert State.string_width(base, long) > view_w / 2
    assert match_left >= state.scroll.offset_x
    assert match_left + State.string_width(base, long) <= state.scroll.offset_x + view_w

    state = jump.(wider)
    assert State.string_width(base, wider) > view_w
    assert match_left >= state.scroll.offset_x
    assert match_left - state.scroll.offset_x < view_w / 2
  end
end
