defmodule ScenicWidgets.TextField.SingleLineNoScrollbarHitTest do
  @moduledoc """
  A one-line field draws no scrollbar (`Renderer.render_scrollbars_in_content/4`
  leaves it out), so no press on it is a scrollbar drag (Merlinex M-584,
  F-482). Before: once the text overflowed the field, a press in the lower
  12 px over the undrawn horizontal thumb started a drag and moved no caret,
  and in a 22 px field that strip is half the field.
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, {w, h}, mode) do
    state =
      State.new(%{
        wrap_mode: :none,
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {w, h}}),
        initial_text: text,
        mode: mode,
        input_mode: :direct,
        focused: true,
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    %{state | focus_time: nil}
  end

  defp input(state, event) do
    case Reducer.process_input(state, event) do
      {:noop, state} -> state
      {:event, _event, state} -> state
    end
  end

  defp press(state, pos), do: input(state, {:cursor_button, {:btn_left, 1, [], pos}})
  defp release(state, pos), do: input(state, {:cursor_button, {:btn_left, 0, [], pos}})
  defp home(state), do: input(state, {:key, {:key_home, 1, []}})

  test "a press in the lower half of an overflowing one-line field puts the caret" do
    # 14 characters in a 140 x 22 field: just wider than the field.
    state = field(String.duplicate("a", 14), {140, 22}, :single_line) |> home()
    assert state.cursor == {1, 1}

    for y <- [12, 15, 18, 21], x <- [30, 60, 100, 130] do
      assert State.scrollbar_hit_test(state, {x, y}) == nil, "a scrollbar hit at #{inspect({x, y})}"

      pressed = state |> press({x, y}) |> release({x, y})
      assert pressed.scrollbar_drag == nil, "a drag started at #{inspect({x, y})}"
      assert pressed.cursor != {1, 1}, "the caret stayed at column 1 after a press at #{inspect({x, y})}"
    end
  end

  test "an unwrapped multi-line field still drags its drawn horizontal thumb" do
    long = String.duplicate("b", 80)
    state = field(long, {200, 100}, :multi_line) |> home()

    hits = for x <- 0..200, State.scrollbar_hit_test(state, {x, 94}) == :x, do: x
    assert hits != [], "no horizontal thumb under the bottom strip of an overflowing body"
  end
end
