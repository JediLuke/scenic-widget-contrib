defmodule ScenicWidgets.TextField.BlinkTimerTest do
  # Scenic re-runs TextField.init/3 in the same process whenever a host hands
  # the field changed params. Each init used to start another caret-blink
  # timer without stopping the last one, so the caret flickered against
  # itself and the timers outlived every re-init (TodoMe B-340 / T-36).
  use ExUnit.Case, async: true

  alias ScenicWidgets.TextField
  alias ScenicWidgets.TextField.State
  alias Widgex.Frame

  @rate 20
  @window 300

  defp state(attrs \\ %{}) do
    %{
      frame: Frame.new(pin: {0, 0}, size: {200, 30}),
      cursor_blink_rate: @rate,
      font: %{
        name: :ibm_plex_mono,
        size: 16,
        path: Path.expand("../../assets/fonts/IBMPlexMono-Regular.ttf", __DIR__)
      }
    }
    |> Map.merge(attrs)
    |> State.new()
  end

  defp count_blinks(n \\ 0) do
    receive do
      :blink -> count_blinks(n + 1)
    after
      0 -> n
    end
  end

  test "a first init starts one blink timer" do
    timer = TextField.start_blink_timer(%Scenic.Scene{assigns: %{}}, state())
    assert timer != nil
    Process.sleep(@window)
    :timer.cancel(timer)
    assert count_blinks() <= div(@window, @rate) + 2
  end

  test "a re-init replaces the blink timer instead of adding another" do
    s = state()
    first = TextField.start_blink_timer(%Scenic.Scene{assigns: %{}}, s)
    live = %Scenic.Scene{assigns: %{state: %{s | cursor_timer: first}}}

    second = TextField.start_blink_timer(live, s)

    third =
      TextField.start_blink_timer(%{live | assigns: %{state: %{s | cursor_timer: second}}}, s)

    Process.sleep(@window)
    :timer.cancel(third)
    blinks = count_blinks()

    # One timer ticks about @window / @rate times; three would tick ~3x that.
    assert blinks <= div(@window, @rate) + 2,
           "#{blinks} blinks in #{@window} ms; one #{@rate} ms timer allows #{div(@window, @rate) + 2}"

    Process.sleep(3 * @rate)
    assert count_blinks() == 0, "a timer kept ticking after the last one was cancelled"
  end

  test "a re-init as read-only stops the blink timer and starts none" do
    s = state()
    first = TextField.start_blink_timer(%Scenic.Scene{assigns: %{}}, s)
    live = %Scenic.Scene{assigns: %{state: %{s | cursor_timer: first}}}

    assert TextField.start_blink_timer(live, state(%{editable: false})) == nil

    Process.sleep(3 * @rate)
    count_blinks()
    Process.sleep(3 * @rate)
    assert count_blinks() == 0
  end
end
