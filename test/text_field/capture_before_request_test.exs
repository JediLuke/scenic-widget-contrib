defmodule ScenicWidgets.TextField.CaptureBeforeRequestTest do
  # A field that starts focused captures :codepoint before it requests it
  # (Merlinex M-720). Request and capture are separate casts to the
  # viewport; a letter the viewport handles between a request and a later
  # capture goes to every scene that requested :codepoint, the host and the
  # field alike, so it was typed twice (a title typed straight after Ctrl+N
  # stored as "Rev6 aat once then"). The guard is the order the viewport
  # receives the field's two casts in, read by tracing the viewport.
  use ExUnit.Case, async: false

  alias ScenicWidgets.TextField

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defmodule Host do
    use Scenic.Scene

    # Requests :codepoint itself, as a host scene does, and draws the field
    # only when the test says so (once it traces the viewport).
    def init(scene, {test, data}, _opts) do
      Scenic.Scene.request_input(scene, [:codepoint])
      send(test, {:host, self()})
      {:ok, Scenic.Scene.assign(scene, test: test, data: data)}
    end

    def handle_input(_input, _context, scene), do: {:noreply, scene}

    def handle_info(:add_field, scene) do
      graph = Scenic.Graph.build() |> TextField.add_to_graph(scene.assigns.data, id: :capture_field)
      send(self(), :report)
      {:noreply, Scenic.Scene.push_graph(scene, graph)}
    end

    def handle_info(:report, scene) do
      case Scenic.Scene.child(scene, :capture_field) do
        {:ok, [pid]} -> send(scene.assigns.test, {:field, pid})
        _ -> Process.send_after(self(), :report, 10)
      end

      {:noreply, scene}
    end
  end

  defp data(focused) do
    %{
      id: :capture_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 40}}),
      initial_text: "New TidBit",
      mode: :single_line,
      input_mode: :direct,
      editable: true,
      focused: focused,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
    }
  end

  # The field's :codepoint casts to the viewport, in the order it got them.
  defp codepoint_casts(vp_pid, field, acc \\ []) do
    receive do
      {:trace, ^vp_pid, :receive, {:"$gen_cast", {kind, inputs, ^field}}}
      when kind in [:_request_input, :_capture_input] ->
        acc = if :codepoint in inputs, do: [kind | acc], else: acc
        codepoint_casts(vp_pid, field, acc)

      {:trace, ^vp_pid, :receive, _other} ->
        codepoint_casts(vp_pid, field, acc)
    after
      300 -> Enum.reverse(acc)
    end
  end

  defp start_field(focused) do
    start_supervised!({Scenic, []})

    {:ok, %Scenic.ViewPort{pid: vp_pid}} =
      Scenic.ViewPort.start(size: {400, 200}, default_scene: {Host, {self(), data(focused)}})

    assert_receive {:host, host}, 2_000
    :erlang.trace(vp_pid, true, [:receive])
    send(host, :add_field)
    assert_receive {:field, field}, 2_000
    casts = codepoint_casts(vp_pid, field)
    :erlang.trace(vp_pid, false, [:receive])
    casts
  end

  test "a field that starts focused captures :codepoint before it requests it" do
    assert start_field(true) == [:_capture_input, :_request_input]
  end

  test "a field that starts unfocused only requests :codepoint" do
    assert start_field(false) == [:_request_input]
  end
end
