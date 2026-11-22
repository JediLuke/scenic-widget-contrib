defmodule ScenicWidgets.TextField.HitTestPressTest do
  # A field drawn under a modal's scrim or a dialog's button used to take the
  # press too: it requests every press and focused on any inside its frame
  # (TodoMe T-122, T-123, T-85, T-110). With `hit_test_press: true` only a
  # press whose context is the field's own hit target counts as inside.
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.{Reducer, Renderer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(opts) do
    State.new(%{
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {200, 32}}),
      initial_text: "abc",
      mode: :single_line,
      input_mode: :direct,
      editable: true,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path},
      focused: Keyword.get(opts, :focused, false),
      hit_test_press: Keyword.get(opts, :hit_test_press, true)
    })
  end

  defp press(state, context) do
    input = TextField.hit_press({:cursor_button, {:btn_left, 1, [], {20, 16}}}, state, context)

    case Reducer.process_input(state, input) do
      {_, new_state} -> new_state
      {_, _, new_state} -> new_state
    end
  end

  test "a press the hit test gives the field focuses it" do
    assert press(field(focused: false), Renderer.hit_target_id()).focused
  end

  test "a press inside the frame with another context does not focus it" do
    refute press(field(focused: false), nil).focused
    refute press(field(focused: false), :scrim).focused
  end

  test "such a press blurs a focused field, as a press outside does" do
    refute press(field(focused: true), nil).focused
  end

  test "such a press leaves the caret and starts no drag" do
    state = press(field(focused: false), nil)
    assert state.cursor == field(focused: false).cursor
    refute state.text_drag
  end

  test "without the option a press inside the frame focuses whatever its context" do
    assert press(field(focused: false, hit_test_press: false), nil).focused
  end

  test "the hit target is drawn over the frame only when the option is on" do
    on = Renderer.initial_render(Scenic.Graph.build(), field([]))

    assert [%{module: Scenic.Primitive.Rectangle, data: {200, 32}} = rect] =
             Scenic.Graph.get(on, Renderer.hit_target_id())

    assert Keyword.get(rect.styles |> Map.to_list(), :input) == [:cursor_pos]

    off = Renderer.initial_render(Scenic.Graph.build(), field(hit_test_press: false))
    assert Scenic.Graph.get(off, Renderer.hit_target_id()) == []
  end
end
