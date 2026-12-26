defmodule ScenicWidgets.TextFieldShiftHeardTest do
  # A field without the keyboard still has to know whether Shift is down: the
  # wheel over it says nothing of it.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}
  alias Widgex.Frame

  defp unfocused do
    State.new(%{
      frame: Frame.new(pin: {0, 0}, size: {400, 200}),
      wrap_mode: :none,
      initial_text: Enum.map_join(1..40, "\n", &"line #{&1} #{String.duplicate("x", 120)}"),
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    })
    |> State.blur()
  end

  defp wheel(state) do
    {:noop, state} = Reducer.process_input(state, {:cursor_scroll, {0, -1, 10, 10}})
    {state.scroll.offset_x > 0, state.scroll.offset_y > 0}
  end

  test "either Shift, held, sends the wheel sideways, and let go, down again" do
    for shift <- [:key_leftshift, :key_rightshift] do
      held = State.hear_shift(unfocused(), {shift, 1, []})
      assert wheel(held) == {true, false}
      assert held |> State.hear_shift({shift, 2, [:shift]}) |> wheel() == {true, false}
      assert held |> State.hear_shift({shift, 0, [:shift]}) |> wheel() == {false, true}
    end
  end

  test "a release that was never heard is made good by the next key" do
    held = State.hear_shift(unfocused(), {:key_leftshift, 1, []})
    assert held |> State.hear_shift({:key_a, 1, [:shift]}) |> wheel() == {true, false}
    assert held |> State.hear_shift({:key_a, 1, []}) |> wheel() == {false, true}
  end
end
