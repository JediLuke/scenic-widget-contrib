defmodule ScenicWidgets.TextField.SettleHeapTest do
  # A field hibernates on the first message after its start, so the garbage
  # its start left (2.6 MB a field in a Merlinex card at 2,512 tidbits) is
  # collected at once, not 3 s later (Merlinex M-685, M-699). Hibernation is
  # invisible to a host, so this is the one guard against a refactor that
  # drops it: the field is drawn in a viewport with no driver and its process
  # is looked at without waking it (`:sys.get_state/1` would).
  use ExUnit.Case, async: false

  alias ScenicWidgets.TextField

  @font_path Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)

  defmodule Host do
    use Scenic.Scene

    # Draws the field, then tells the test its pid once it has started.
    def init(scene, {test, data}, _opts) do
      graph = Scenic.Graph.build() |> TextField.add_to_graph(data, id: :settle_field)
      send(self(), :report)
      {:ok, scene |> Scenic.Scene.assign(test: test) |> Scenic.Scene.push_graph(graph)}
    end

    def handle_info(:report, scene) do
      case Scenic.Scene.child(scene, :settle_field) do
        {:ok, [pid]} -> send(scene.assigns.test, {:field, pid})
        _ -> Process.send_after(self(), :report, 10)
      end

      {:noreply, scene}
    end
  end

  defp data do
    %{
      id: :settle_field,
      frame: Widgex.Frame.new(%{pin: {0, 0}, size: {300, 120}}),
      initial_text: "a field just started",
      mode: :multi_line,
      input_mode: :direct,
      editable: true,
      focused: false,
      font: %{name: :ibm_plex_mono, size: 16, path: @font_path}
    }
  end

  # A hibernated gen_server waits in `:gen_server.loop_hibernate/4` (OTP 28+)
  # or in `:erlang.hibernate/3` (older).
  defp hibernating?(pid) do
    case Process.info(pid, :current_function) do
      {:current_function, {:gen_server, :loop_hibernate, _}} -> true
      {:current_function, {:erlang, :hibernate, 3}} -> true
      _ -> false
    end
  end

  defp wait_for(fun, ms) do
    cond do
      value = fun.() ->
        value

      ms <= 0 ->
        flunk("timed out")

      true ->
        Process.sleep(20)
        wait_for(fun, ms - 20)
    end
  end

  test "a field hibernates well before the 3 s settle, right after its start" do
    # Scenic's own supervisor (a host app puts it in its tree); the one
    # viewport has no driver, so nothing is drawn to a display.
    start_supervised!({Scenic, []})
    started = System.monotonic_time(:millisecond)
    {:ok, _vp} = Scenic.ViewPort.start(size: {400, 200}, default_scene: {Host, {self(), data()}})
    assert_receive {:field, pid}, 2_000

    wait_for(fn -> hibernating?(pid) end, 1_500)

    assert System.monotonic_time(:millisecond) - started < 2_000,
           "hibernated only at the 3 s settle"
  end
end
