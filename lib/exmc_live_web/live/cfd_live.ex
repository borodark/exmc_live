defmodule ExmcLiveWeb.CfdLive do
  @moduledoc """
  Live CFD observability dashboard (residuals + halo latency).

  Designed to match Exmc Live UX standards while visualizing CFD metrics.
  """

  use ExmcLiveWeb, :live_view

  @tick_ms 250

  @impl true
  def mount(_params, _session, socket) do
    socket =
      assign(socket,
        running: false,
        iter: 0,
        partitions: 2,
        residuals: %{U: 1.0, p: 1.0},
        halo_ms: 0.5,
        per_part: %{}
      )

    {:ok, socket}
  end

  @impl true
  def handle_event("start", %{"partitions" => parts}, socket) do
    parts = parse_int_or(parts, socket.assigns.partitions)
    socket = assign(socket, running: true, partitions: parts)
    if connected?(socket), do: schedule_tick()
    {:noreply, socket}
  end

  def handle_event("stop", _params, socket) do
    {:noreply, assign(socket, running: false)}
  end

  @impl true
  def handle_info(:tick, socket) do
    socket =
      if socket.assigns.running do
        {residuals, halo_ms, per_part} = next_metrics(socket.assigns)

        payload = %{
          iter: socket.assigns.iter + 1,
          residuals: residuals,
          halo_ms: halo_ms
        }

        socket
        |> push_event("cfd_metrics", payload)
        |> assign(
          iter: socket.assigns.iter + 1,
          residuals: residuals,
          halo_ms: halo_ms,
          per_part: per_part
        )
      else
        socket
      end

    if socket.assigns.running, do: schedule_tick()
    {:noreply, socket}
  end

  defp schedule_tick do
    Process.send_after(self(), :tick, @tick_ms)
  end

  defp next_metrics(assigns) do
    dec = fn v -> max(v * (0.92 + :rand.uniform() * 0.04), 1.0e-8) end

    residuals = %{
      U: dec.(assigns.residuals.U),
      p: dec.(assigns.residuals.p)
    }

    halo_ms = Float.round(0.2 + :rand.uniform() * 1.2, 3)

    per_part =
      for part <- 0..(assigns.partitions - 1), into: %{} do
        {part, %{U: dec.(residuals.U), p: dec.(residuals.p)}}
      end

    {residuals, halo_ms, per_part}
  end

  defp parse_int_or(value, fallback) do
    case Integer.parse(to_string(value)) do
      {v, _} -> v
      :error -> fallback
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-zinc-950 text-zinc-100">
      <div class="mx-auto max-w-6xl px-6 py-8">
        <div class="flex items-center justify-between">
          <div>
            <h1 class="text-2xl font-semibold text-zinc-50">CFD Observability Live</h1>
            <p class="text-sm text-zinc-400">
              Residual trends and halo latency, updated in real time.
            </p>
          </div>
          <div class="flex items-center gap-3">
            <form phx-change="start" phx-submit="start" class="flex items-center gap-2">
              <label class="text-xs text-zinc-400">Partitions</label>
              <select name="partitions" class="rounded bg-zinc-900 text-zinc-100 text-sm px-2 py-1">
                <option value="2" selected={@partitions == 2}>2</option>
                <option value="4" selected={@partitions == 4}>4</option>
                <option value="8" selected={@partitions == 8}>8</option>
              </select>
              <button
                type="submit"
                class="rounded bg-emerald-600 px-3 py-1 text-sm font-medium hover:bg-emerald-500"
              >
                Start
              </button>
            </form>
            <button
              phx-click="stop"
              class="rounded bg-zinc-800 px-3 py-1 text-sm font-medium hover:bg-zinc-700"
            >
              Stop
            </button>
          </div>
        </div>

        <div class="mt-6 grid grid-cols-1 gap-6 md:grid-cols-2">
          <div class="rounded-lg border border-zinc-800 bg-zinc-900/40 p-4">
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-semibold text-zinc-200">Residuals</h2>
              <span class="text-xs text-zinc-500">iter #{@iter}</span>
            </div>
            <div id="cfd-residuals" phx-hook="CfdResidualChart" class="h-56">
              <canvas class="h-full w-full"></canvas>
            </div>
          </div>

          <div class="rounded-lg border border-zinc-800 bg-zinc-900/40 p-4">
            <div class="flex items-center justify-between">
              <h2 class="text-sm font-semibold text-zinc-200">Halo Latency</h2>
              <span class="text-xs text-zinc-500">#{@halo_ms} ms</span>
            </div>
            <div id="cfd-latency" phx-hook="CfdLatencyChart" class="h-56">
              <canvas class="h-full w-full"></canvas>
            </div>
          </div>
        </div>

        <div class="mt-6 rounded-lg border border-zinc-800 bg-zinc-900/40 p-4">
          <div class="flex items-center justify-between">
            <h2 class="text-sm font-semibold text-zinc-200">Per-Partition Residuals</h2>
            <span class="text-xs text-zinc-500">partitions #{@partitions}</span>
          </div>
          <div class="mt-3 grid grid-cols-1 gap-3 md:grid-cols-2">
            <%= for {part, res} <- Enum.sort(@per_part) do %>
              <div class="rounded border border-zinc-800 bg-zinc-950/40 px-3 py-2">
                <div class="flex items-center justify-between">
                  <span class="text-xs uppercase text-zinc-500">Partition <%= part %></span>
                  <span class="text-xs text-zinc-400">U <%= format_float(res.U) %></span>
                </div>
                <div class="text-xs text-zinc-500">p <%= format_float(res.p) %></div>
              </div>
            <% end %>
          </div>
        </div>
      </div>
    </div>
    """
  end

  defp format_float(value) when is_number(value), do: :erlang.float_to_binary(value, decimals: 6)
  defp format_float(_value), do: "-"
end
