defmodule ScenicWidgets.TextField.JoinedGraphemeCaretTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField.{Reducer, State}
  alias Widgex.Frame

  # GLFW types an emoji picker's 👍🏽 as two codepoint events: the skin tone
  # joins the thumb and adds no column (QA B-177).
  for mode <- [:single_line, :multi_line] do
    test "#{mode}: a skin tone typed after 👍 leaves the caret right after it" do
      state =
        %{
          State.new(%{
            id: :joined,
            frame: Frame.new(pin: {0, 0}, size: {600, 200}),
            initial_text: "abcdx",
            mode: unquote(mode),
            font: %{
              name: :ibm_plex_mono,
              size: 16,
              path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
            }
          })
          | focused: true,
            cursor: {1, 5}
        }

      state =
        Enum.reduce(["👍", "🏽", "Q"], state, fn char, state ->
          {:event, _, state} = Reducer.process_input(state, {:codepoint, {char, []}})
          state
        end)

      assert state.lines == ["abcd👍🏽Qx"]
      assert state.cursor == {1, 7}
    end
  end
end
