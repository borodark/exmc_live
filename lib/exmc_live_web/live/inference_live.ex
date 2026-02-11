defmodule ExmcLiveWeb.InferenceLive do
  use ExmcLiveWeb, :live_view

  alias ExmcLive.Models

  @buffer_size 5
  @ess_recompute_interval 50

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       status: :idle,
       model_type: :conjugate,
       obs_input: Models.default_obs(:conjugate),
       num_samples: 500,
       num_warmup: 200,
       # Accumulated sample data per variable: %{var_name => [float]}
       samples: %{},
       # Buffer of samples not yet flushed
       buffer: [],
       buffer_count: 0,
       # Running stats
       sample_count: 0,
       total_samples: 500,
       var_names: [],
       model_info: nil,
       # Diagnostics
       diagnostics: %{},
       divergence_count: 0,
       total_accept_prob: 0.0,
       tree_depths: %{},
       # Latency tracking
       warmup_start: nil,
       sampling_start: nil,
       last_sample_time: nil,
       warmup_time_ms: nil,
       first_update_time_ms: nil,
       per_sample_us: nil,
       total_time_s: nil
     )}
  end

  @impl true
  def handle_event("select_model", %{"model" => model_str}, socket) do
    model_type = String.to_existing_atom(model_str)
    {:noreply, assign(socket, model_type: model_type, obs_input: Models.default_obs(model_type))}
  end

  def handle_event("update_form", %{"config" => params}, socket) do
    assigns = [obs_input: params["obs"] || socket.assigns.obs_input]
    assigns = maybe_parse_int(assigns, params, "num_warmup", :num_warmup)
    assigns = maybe_parse_int(assigns, params, "num_samples", :num_samples)
    {:noreply, assign(socket, assigns)}
  end

  def handle_event("start_sampling", %{"config" => params}, socket) do
    socket =
      assign(socket,
        obs_input: params["obs"] || socket.assigns.obs_input,
        num_warmup: parse_int_or(params["num_warmup"], socket.assigns.num_warmup),
        num_samples: parse_int_or(params["num_samples"], socket.assigns.num_samples)
      )

    do_start_sampling(socket)
  end

  def handle_event("start_sampling", _params, socket) do
    do_start_sampling(socket)
  end

  defp do_start_sampling(socket) do
    obs_values = parse_observations(socket.assigns.obs_input)

    if obs_values == [] do
      {:noreply, put_flash(socket, :error, "Enter at least one observation value.")}
    else
      {ir, init, var_names, info} = Models.build(socket.assigns.model_type, obs_values)

      now = System.monotonic_time(:microsecond)
      lv_pid = self()
      num_samples = socket.assigns.num_samples
      num_warmup = socket.assigns.num_warmup

      Task.start(fn ->
        Exmc.NUTS.Sampler.sample_stream(ir, lv_pid, init,
          num_samples: num_samples,
          num_warmup: num_warmup,
          ncp: false,
          seed: :rand.uniform(1_000_000)
        )
      end)

      empty_samples = Map.new(var_names, fn v -> {v, []} end)

      {:noreply,
       assign(socket,
         status: :warming_up,
         var_names: var_names,
         model_info: info,
         samples: empty_samples,
         buffer: [],
         buffer_count: 0,
         sample_count: 0,
         total_samples: num_samples,
         diagnostics: %{},
         divergence_count: 0,
         total_accept_prob: 0.0,
         tree_depths: %{},
         warmup_start: now,
         sampling_start: nil,
         last_sample_time: nil,
         warmup_time_ms: nil,
         first_update_time_ms: nil,
         per_sample_us: nil,
         total_time_s: nil
       )}
    end
  end

  @impl true
  def handle_info({:exmc_sample, i, point_map, step_stat}, socket) do
    now = System.monotonic_time(:microsecond)

    socket =
      if socket.assigns.status == :warming_up do
        warmup_ms = (now - socket.assigns.warmup_start) / 1_000

        assign(socket,
          status: :sampling,
          sampling_start: now,
          warmup_time_ms: Float.round(warmup_ms, 1)
        )
      else
        socket
      end

    # Extract scalar values from point_map
    sample_entry =
      Map.new(socket.assigns.var_names, fn var ->
        val = point_map[var]
        {var, if(is_struct(val, Nx.Tensor), do: Nx.to_number(val), else: val)}
      end)

    # Accumulate step stats
    div_inc = if step_stat[:divergent], do: 1, else: 0
    accept = step_stat[:accept_prob] || 0.0
    accept = if is_number(accept), do: accept, else: Nx.to_number(accept)
    depth = step_stat[:tree_depth] || 0
    depth = if is_number(depth), do: depth, else: Nx.to_number(depth)

    buffer = [sample_entry | socket.assigns.buffer]
    buffer_count = socket.assigns.buffer_count + 1

    socket =
      assign(socket,
        buffer: buffer,
        buffer_count: buffer_count,
        divergence_count: socket.assigns.divergence_count + div_inc,
        total_accept_prob: socket.assigns.total_accept_prob + accept,
        tree_depths: Map.update(socket.assigns.tree_depths, depth, 1, &(&1 + 1))
      )

    if buffer_count >= @buffer_size or i == socket.assigns.total_samples do
      flush_buffer(socket, i, now)
    else
      socket = assign(socket, last_sample_time: now)
      {:noreply, socket}
    end
  end

  def handle_info({:exmc_done, _num_samples}, socket) do
    now = System.monotonic_time(:microsecond)

    total_s =
      if socket.assigns.warmup_start do
        (now - socket.assigns.warmup_start) / 1_000_000
      else
        0.0
      end

    socket =
      socket
      |> assign(status: :done, total_time_s: Float.round(total_s, 2))
      |> push_event("sampling_done", %{total_time_s: Float.round(total_s, 2)})

    {:noreply, socket}
  end

  def handle_info(_msg, socket), do: {:noreply, socket}

  defp flush_buffer(socket, _i, now) do
    buffer = Enum.reverse(socket.assigns.buffer)
    var_names = socket.assigns.var_names

    # Merge buffer into accumulated samples
    new_samples =
      Map.new(var_names, fn var ->
        new_vals = Enum.map(buffer, fn entry -> entry[var] end)
        {var, socket.assigns.samples[var] ++ new_vals}
      end)

    sample_count = socket.assigns.sample_count + length(buffer)

    # Compute running diagnostics
    diagnostics =
      Map.new(var_names, fn var ->
        vals = new_samples[var]
        n = length(vals)
        mean = Enum.sum(vals) / max(n, 1)

        variance =
          if n > 1,
            do: Enum.sum(Enum.map(vals, fn v -> (v - mean) * (v - mean) end)) / (n - 1),
            else: 0.0

        std = :math.sqrt(max(variance, 0.0))

        ess =
          if rem(sample_count, @ess_recompute_interval) < @buffer_size and n >= 10 do
            try do
              Exmc.Diagnostics.ess(Nx.tensor(vals, type: :f64)) |> Nx.to_number()
            rescue
              _ -> nil
            end
          else
            get_in(socket.assigns.diagnostics, [var, :ess])
          end

        {var, %{mean: Float.round(mean, 4), std: Float.round(std, 4), ess: ess, n: n}}
      end)

    avg_accept =
      if sample_count > 0,
        do: Float.round(socket.assigns.total_accept_prob / sample_count, 3),
        else: 0.0

    # Per-sample latency
    per_sample_us =
      if socket.assigns.sampling_start && sample_count > 0 do
        (now - socket.assigns.sampling_start) / sample_count
      else
        socket.assigns.per_sample_us
      end

    # First update time
    first_update_ms =
      socket.assigns.first_update_time_ms ||
        if socket.assigns.warmup_start,
          do: Float.round((now - socket.assigns.warmup_start) / 1_000, 1)

    # Build payload for charts
    points_payload =
      Map.new(var_names, fn var ->
        new_vals = Enum.map(buffer, fn entry -> entry[var] end)
        {var, new_vals}
      end)

    payload = %{
      points: points_payload,
      count: sample_count,
      total: socket.assigns.total_samples,
      diagnostics: diagnostics,
      avg_accept: avg_accept,
      divergences: socket.assigns.divergence_count,
      per_sample_us: if(per_sample_us, do: Float.round(per_sample_us, 0), else: nil)
    }

    socket =
      socket
      |> assign(
        samples: new_samples,
        buffer: [],
        buffer_count: 0,
        sample_count: sample_count,
        diagnostics: diagnostics,
        last_sample_time: now,
        first_update_time_ms: first_update_ms,
        per_sample_us: per_sample_us
      )
      |> push_event("new_samples", payload)

    {:noreply, socket}
  end

  defp parse_observations(input) do
    input
    |> String.split(~r/[,\s]+/, trim: true)
    |> Enum.reduce([], fn s, acc ->
      case Float.parse(s) do
        {f, _} -> [f | acc]
        :error -> acc
      end
    end)
    |> Enum.reverse()
  end

  defp maybe_parse_int(assigns, params, key, assign_key) do
    case params[key] do
      nil ->
        assigns

      val ->
        case Integer.parse(to_string(val)) do
          {n, _} when n > 0 -> [{assign_key, n} | assigns]
          _ -> assigns
        end
    end
  end

  defp parse_int_or(nil, default), do: default

  defp parse_int_or(val, default) do
    case Integer.parse(to_string(val)) do
      {n, _} when n > 0 -> n
      _ -> default
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="space-y-6">
      <%!-- Header --%>
      <div class="flex items-center justify-between">
        <h1 class="text-2xl font-bold text-amber-400">Exmc Live Inference</h1>
        <span class="text-sm text-zinc-500">BEAM-native streaming MCMC</span>
      </div>

      <%!-- Control Panel --%>
      <form
        phx-change="update_form"
        phx-submit="start_sampling"
        class="bg-zinc-900 rounded-lg p-4 border border-zinc-800"
      >
        <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
          <%!-- Model Selection --%>
          <div>
            <label class="block text-sm font-medium text-zinc-400 mb-2">Model</label>
            <div class="space-y-1">
              <label
                :for={
                  {type, label} <- [
                    {:conjugate, "Conjugate Normal-Normal (1 RV)"},
                    {:two_param, "Two-Parameter Normal (2 RVs)"},
                    {:hierarchical, "Hierarchical Normal (5 RVs)"}
                  ]
                }
                class="flex items-center gap-2 cursor-pointer"
              >
                <input
                  type="radio"
                  name="model"
                  value={type}
                  checked={@model_type == type}
                  phx-click="select_model"
                  phx-value-model={type}
                  class="text-amber-500"
                  disabled={@status in [:warming_up, :sampling]}
                />
                <span class="text-sm text-zinc-300">{label}</span>
              </label>
            </div>
          </div>

          <%!-- Config --%>
          <div class="space-y-3">
            <div>
              <label class="block text-sm font-medium text-zinc-400 mb-1">Observations</label>
              <input
                type="text"
                name="config[obs]"
                value={@obs_input}
                class="w-full bg-zinc-800 border border-zinc-700 rounded px-3 py-1.5 text-sm text-zinc-100 focus:border-amber-500 focus:ring-amber-500"
                disabled={@status in [:warming_up, :sampling]}
                placeholder="e.g. 5.0, 3.0, 4.0"
              />
            </div>
            <div class="flex gap-3">
              <div class="flex-1">
                <label class="block text-xs text-zinc-500 mb-1">Warmup</label>
                <input
                  type="number"
                  name="config[num_warmup]"
                  value={@num_warmup}
                  class="w-full bg-zinc-800 border border-zinc-700 rounded px-2 py-1 text-sm text-zinc-100"
                  disabled={@status in [:warming_up, :sampling]}
                  min="50"
                />
              </div>
              <div class="flex-1">
                <label class="block text-xs text-zinc-500 mb-1">Samples</label>
                <input
                  type="number"
                  name="config[num_samples]"
                  value={@num_samples}
                  class="w-full bg-zinc-800 border border-zinc-700 rounded px-2 py-1 text-sm text-zinc-100"
                  disabled={@status in [:warming_up, :sampling]}
                  min="10"
                />
              </div>
            </div>
          </div>
        </div>

        <%!-- Sample Button --%>
        <div class="mt-4">
          <button
            type="submit"
            disabled={@status in [:warming_up, :sampling]}
            class={"px-6 py-2 rounded font-medium text-sm " <>
              if(@status in [:warming_up, :sampling],
                do: "bg-zinc-700 text-zinc-500 cursor-not-allowed",
                else: "bg-amber-500 text-zinc-950 hover:bg-amber-400"
              )}
          >
            {case @status do
              :idle -> "Sample"
              :warming_up -> "Warming up..."
              :sampling -> "Sampling... (#{@sample_count}/#{@total_samples})"
              :done -> "Sample Again"
            end}
          </button>
          <%= if @model_info do %>
            <span class="ml-3 text-sm text-zinc-500">{@model_info.description}</span>
          <% end %>
        </div>
      </form>

      <%!-- Latency Panel --%>
      <%= if @status != :idle do %>
        <div class="bg-zinc-900 rounded-lg p-4 border border-zinc-800">
          <h2 class="text-sm font-medium text-zinc-400 mb-2">Latency</h2>
          <div class="grid grid-cols-2 md:grid-cols-4 gap-4 text-center">
            <div>
              <div class="text-lg font-mono text-amber-400">
                {if @warmup_time_ms, do: "#{@warmup_time_ms} ms", else: "..."}
              </div>
              <div class="text-xs text-zinc-500">Warmup</div>
            </div>
            <div>
              <div class="text-lg font-mono text-amber-400">
                {if @first_update_time_ms, do: "#{@first_update_time_ms} ms", else: "..."}
              </div>
              <div class="text-xs text-zinc-500">First Update</div>
            </div>
            <div>
              <div class="text-lg font-mono text-amber-400">
                {if @per_sample_us, do: "#{round(@per_sample_us)} us", else: "..."}
              </div>
              <div class="text-xs text-zinc-500">Per Sample</div>
            </div>
            <div>
              <div class="text-lg font-mono text-amber-400">
                {if @total_time_s, do: "#{@total_time_s} s", else: "..."}
              </div>
              <div class="text-xs text-zinc-500">Total</div>
            </div>
          </div>

          <%!-- Progress bar --%>
          <%= if @status == :sampling do %>
            <div class="mt-3 h-1.5 bg-zinc-800 rounded-full overflow-hidden">
              <div
                class="h-full bg-amber-500 transition-all duration-200"
                style={"width: #{Float.round(@sample_count / max(@total_samples, 1) * 100, 1)}%"}
              >
              </div>
            </div>
          <% end %>
        </div>
      <% end %>

      <%!-- Charts --%>
      <%= if @status != :idle do %>
        <div class="grid grid-cols-1 md:grid-cols-2 gap-4">
          <div :for={var <- @var_names} class="bg-zinc-900 rounded-lg p-4 border border-zinc-800">
            <h3 class="text-sm font-medium text-amber-400 mb-2">{var} — Trace</h3>
            <div id={"trace-#{var}"} phx-hook="TraceChart" data-var={var} class="h-48">
              <canvas></canvas>
            </div>
          </div>
          <div :for={var <- @var_names} class="bg-zinc-900 rounded-lg p-4 border border-zinc-800">
            <h3 class="text-sm font-medium text-amber-400 mb-2">{var} — Histogram</h3>
            <div id={"hist-#{var}"} phx-hook="HistogramChart" data-var={var} class="h-48">
              <canvas></canvas>
            </div>
          </div>
        </div>
      <% end %>

      <%!-- Diagnostics Table --%>
      <%= if @diagnostics != %{} do %>
        <div class="bg-zinc-900 rounded-lg p-4 border border-zinc-800">
          <h2 class="text-sm font-medium text-zinc-400 mb-2">Diagnostics</h2>
          <table class="w-full text-sm">
            <thead>
              <tr class="text-zinc-500 border-b border-zinc-800">
                <th class="text-left py-1 pr-4">Variable</th>
                <th class="text-right py-1 px-3">Mean</th>
                <th class="text-right py-1 px-3">Std</th>
                <th class="text-right py-1 px-3">ESS</th>
                <th class="text-right py-1 px-3">N</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={var <- @var_names} class="border-b border-zinc-800/50">
                <td class="py-1 pr-4 font-mono text-amber-400">{var}</td>
                <td class="text-right py-1 px-3 font-mono">{@diagnostics[var][:mean]}</td>
                <td class="text-right py-1 px-3 font-mono">{@diagnostics[var][:std]}</td>
                <td class="text-right py-1 px-3 font-mono">
                  {if @diagnostics[var][:ess], do: round(@diagnostics[var][:ess]), else: "—"}
                </td>
                <td class="text-right py-1 px-3 font-mono">{@diagnostics[var][:n]}</td>
              </tr>
            </tbody>
          </table>
          <div class="mt-2 flex gap-6 text-xs text-zinc-500">
            <span>
              Divergences:
              <span class={"font-mono " <> if(@divergence_count > 0, do: "text-red-400", else: "text-zinc-400")}>
                {@divergence_count}
              </span>
            </span>
            <span>
              Avg Accept:
              <span class="font-mono text-zinc-400">
                {if @sample_count > 0,
                  do: Float.round(@total_accept_prob / @sample_count, 3),
                  else: "—"}
              </span>
            </span>
          </div>
        </div>
      <% end %>

      <%!-- Analytic Comparison (conjugate only) --%>
      <%= if @model_info && Map.has_key?(@model_info, :analytic) && @status == :done do %>
        <div class="bg-zinc-900 rounded-lg p-4 border border-amber-900/30">
          <h2 class="text-sm font-medium text-amber-400 mb-2">Analytic Posterior Comparison</h2>
          <table class="w-full text-sm">
            <thead>
              <tr class="text-zinc-500 border-b border-zinc-800">
                <th class="text-left py-1">Variable</th>
                <th class="text-right py-1 px-3">MCMC Mean</th>
                <th class="text-right py-1 px-3">Analytic Mean</th>
                <th class="text-right py-1 px-3">MCMC Std</th>
                <th class="text-right py-1 px-3">Analytic Std</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={{var, analytic} <- @model_info.analytic}>
                <td class="py-1 font-mono text-amber-400">{var}</td>
                <td class="text-right py-1 px-3 font-mono">
                  {@diagnostics[Atom.to_string(var)][:mean]}
                </td>
                <td class="text-right py-1 px-3 font-mono">{Float.round(analytic.mean, 4)}</td>
                <td class="text-right py-1 px-3 font-mono">
                  {@diagnostics[Atom.to_string(var)][:std]}
                </td>
                <td class="text-right py-1 px-3 font-mono">{Float.round(analytic.std, 4)}</td>
              </tr>
            </tbody>
          </table>
        </div>
      <% end %>
    </div>
    """
  end
end
