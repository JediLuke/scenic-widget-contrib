defmodule ScenicWidgets.TextField.DirectClipboardActionTest do
  @moduledoc """
  `{:action, :copy | :cut | :paste}` on a direct-mode field (Merlinex M-99):
  a host's Edit menu sends these, and the field answers exactly as it does to
  Ctrl+C, Ctrl+X and Ctrl+V, with the same clipboard events, whether or not
  it holds the keyboard (the menu has it while it is open).
  """
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defp field(text, focused) do
    state =
      State.new(%{
        id: :field,
        frame: Widgex.Frame.new(%{pin: {0, 0}, size: {400, 200}}),
        initial_text: text,
        mode: :single_line,
        input_mode: :direct,
        focused: focused,
        font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
      })

    %{state | cursor: {1, String.length(text) + 1}, focus_time: nil}
  end

  # "beta" selected in "alpha beta"
  defp selected(focused \\ true),
    do: %{field("alpha beta", focused) | selection: {{1, 7}, {1, 11}}, cursor: {1, 11}}

  for focused <- [true, false] do
    test "copy sends the selection and leaves the text (focused: #{focused})" do
      state = selected(unquote(focused))

      assert {:event, {:clipboard_copy, :field, "beta"}, after_copy} =
               Reducer.process_action(state, :copy)

      assert State.get_text(after_copy) == "alpha beta"
    end

    test "cut sends the selection and takes it out (focused: #{focused})" do
      state = selected(unquote(focused))

      assert {:event, {:clipboard_cut, :field, "beta"}, after_cut} =
               Reducer.process_action(state, :cut)

      assert State.get_text(after_cut) == "alpha "
    end
  end

  test "copy and cut with nothing selected change nothing" do
    state = field("alpha beta", true)
    assert {:noop, ^state} = Reducer.process_action(state, :copy)
    assert {:noop, ^state} = Reducer.process_action(state, :cut)
  end

  test "paste asks for the clipboard, as Ctrl+V does" do
    state = field("alpha", true)

    assert {:event, {:clipboard_paste_requested, :field}, ^state} =
             Reducer.process_action(state, :paste)

    assert Reducer.process_action(state, :paste) ==
             Reducer.process_input(state, {:key, {:key_v, 1, [:ctrl]}})
  end
end
