defmodule ScenicWidgets.ListSelectorNoCancelTest do
  use ExUnit.Case, async: true

  alias ScenicWidgets.ListSelectorDialog.{State, Renderer}

  # Merlinex M-653 (F-543): a checkable dialog whose ticks are written at once
  # has nothing to cancel, so its host asks for one button with
  # `cancel_label: false`. Escape and a press outside still close it.
  defp new(opts), do: State.new(Map.merge(%{frame: %{size: {1600, 1300}}, items: [%{name: "Alpha", description: "1"}]}, opts))

  defp texts(graph) do
    graph
    |> Scenic.Graph.find(fn _id -> true end)
    |> Enum.flat_map(fn
      %Scenic.Primitive{module: Scenic.Primitive.Text, data: text} -> [text]
      _ -> []
    end)
  end

  test "cancel_label: false draws the confirm button only" do
    s = new(%{confirm_label: "Done", cancel_label: false})
    refute State.cancel_button?(s)
    t = texts(Renderer.render(s))
    assert "Done" in t
    refute "Close" in t
    refute "Cancel" in t
  end

  test "a cancel label is drawn as before, and Cancel is the default" do
    assert "Close" in texts(Renderer.render(new(%{cancel_label: "Close"})))
    s = new(%{})
    assert State.cancel_button?(s)
    assert "Cancel" in texts(Renderer.render(s))
  end
end
