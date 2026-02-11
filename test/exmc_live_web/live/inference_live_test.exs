defmodule ExmcLiveWeb.InferenceLiveTest do
  use ExmcLiveWeb.ConnCase

  import Phoenix.LiveViewTest

  # ── Mount & Rendering ──────────────────────────────────────────

  test "mounts and renders control panel", %{conn: conn} do
    {:ok, view, html} = live(conn, "/")

    assert html =~ "Exmc Live Inference"
    assert html =~ "Conjugate Normal-Normal"
    assert html =~ "Two-Parameter Normal"
    assert html =~ "Hierarchical Normal"
    assert html =~ "5.0, 3.0, 4.0, 6.0, 5.5"
    assert has_element?(view, "button[type=submit]", "Sample")
  end

  test "initial state is idle with no charts or diagnostics", %{conn: conn} do
    {:ok, _view, html} = live(conn, "/")

    # No latency panel when idle ("Warmup" appears as a form label, so check "Latency" header)
    refute html =~ "Latency"
    refute html =~ "First Update"
    # No diagnostics table
    refute html =~ "Diagnostics"
    # No trace/histogram charts
    refute html =~ "Trace"
    refute html =~ "Histogram"
  end

  # ── Model Selection ────────────────────────────────────────────

  test "model selection changes default observations", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    html = view |> element("input[value=two_param]") |> render_click()
    assert html =~ "2.1, 3.5, 2.8, 4.1, 3.2, 2.9"
  end

  test "selecting hierarchical model shows its default obs", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    html = view |> element("input[value=hierarchical]") |> render_click()
    assert html =~ "1.2, 1.5, 1.8, 1.1, 4.5, 5.0, 4.8, 5.2"
  end

  test "switching models back preserves per-model defaults", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view |> element("input[value=two_param]") |> render_click()
    html = view |> element("input[value=conjugate]") |> render_click()
    assert html =~ "5.0, 3.0, 4.0, 6.0, 5.5"
  end

  # ── Form Updates ───────────────────────────────────────────────

  test "form change updates config", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "1.0, 2.0", num_warmup: "100", num_samples: "300"}})
    |> render_change()

    html = render(view)
    assert html =~ "1.0, 2.0"
  end

  test "invalid warmup/samples values are ignored", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{num_warmup: "-5", num_samples: "abc"}})
    |> render_change()

    # Should still show defaults (200, 500)
    html = render(view)
    assert html =~ "200"
    assert html =~ "500"
  end

  # ── Sampling: Empty Observations ───────────────────────────────

  test "starting sampling with empty observations shows error", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: ""}})
    |> render_change()

    html = view |> form("form", %{config: %{obs: ""}}) |> render_submit()
    assert html =~ "Enter at least one observation"
  end

  test "starting sampling with non-numeric observations shows error", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    html = view |> form("form", %{config: %{obs: "abc, xyz"}}) |> render_submit()
    assert html =~ "Enter at least one observation"
  end

  # ── Sampling: Message Handling (simulated) ─────────────────────

  test "submit transitions to warming_up, first sample transitions out", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # render_submit returns HTML with :warming_up state immediately
    html =
      view
      |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "10"}})
      |> render_submit()

    assert html =~ "Warming up"

    # Simulate first sample arriving — transitions from warming_up to sampling
    send(
      view.pid,
      {:exmc_sample, 1, %{"mu" => 4.5}, %{divergent: false, accept_prob: 0.85, tree_depth: 2}}
    )

    html = render(view)

    # After receiving a sample, no longer in warming_up state
    # (May be :sampling or :done if a background Task from earlier test completed via PID reuse)
    refute html =~ "Warming up"
  end

  test "receiving exmc_done transitions to done state", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "5"}})
    |> render_submit()

    # Send samples to fill buffer and flush
    for i <- 1..5 do
      point_map = %{"mu" => 4.0 + :rand.uniform()}
      step_stat = %{divergent: false, accept_prob: 0.9, tree_depth: 2}
      send(view.pid, {:exmc_sample, i, point_map, step_stat})
    end

    # Send done
    send(view.pid, {:exmc_done, 5})

    html = render(view)
    assert html =~ "Sample Again"
  end

  test "diagnostics table appears after samples flush", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "20"}})
    |> render_submit()

    # Send 5 samples (buffer_size) to trigger a flush
    for i <- 1..5 do
      point_map = %{"mu" => 4.0 + i * 0.1}
      step_stat = %{divergent: false, accept_prob: 0.9, tree_depth: 2}
      send(view.pid, {:exmc_sample, i, point_map, step_stat})
    end

    html = render(view)
    assert html =~ "Diagnostics"
    assert html =~ "mu"
    assert html =~ "Mean"
    assert html =~ "Std"
    assert html =~ "ESS"
  end

  test "divergent samples are counted", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "20"}})
    |> render_submit()

    # Send 5 samples, 2 divergent
    for i <- 1..5 do
      divergent = i in [2, 4]
      point_map = %{"mu" => 4.0 + i * 0.1}
      step_stat = %{divergent: divergent, accept_prob: 0.9, tree_depth: 2}
      send(view.pid, {:exmc_sample, i, point_map, step_stat})
    end

    html = render(view)
    assert html =~ "Divergences"
    assert html =~ ">2<"
  end

  test "latency panel shows metrics after sampling starts", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "20"}})
    |> render_submit()

    # Must see latency panel
    html = render(view)
    assert html =~ "Latency"
    assert html =~ "Warmup"
    assert html =~ "First Update"
    assert html =~ "Per Sample"
    assert html =~ "Total"
  end

  test "chart containers render for each variable", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # Start two_param model
    view |> element("input[value=two_param]") |> render_click()

    view
    |> form("form", %{config: %{obs: "2.0, 3.0", num_warmup: "5000", num_samples: "10"}})
    |> render_submit()

    html = render(view)
    # Should see trace and histogram containers for both vars
    assert html =~ "mu — Trace"
    assert html =~ "sigma — Trace"
    assert html =~ "mu — Histogram"
    assert html =~ "sigma — Histogram"
  end

  test "unknown messages are ignored", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    send(view.pid, {:some_random_message, "hello"})
    html = render(view)
    # Should still be idle, no crash
    assert html =~ "Sample"
  end

  # ── Analytic Comparison (conjugate model) ──────────────────────

  test "analytic comparison shows after conjugate sampling completes", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # Start conjugate model (high warmup so real sampler doesn't race)
    view
    |> form("form", %{config: %{obs: "5.0, 3.0, 4.0", num_warmup: "5000", num_samples: "10"}})
    |> render_submit()

    # Send 10 samples + done
    for i <- 1..10 do
      send(
        view.pid,
        {:exmc_sample, i, %{"mu" => 3.8 + :rand.uniform() * 0.4},
         %{divergent: false, accept_prob: 0.9, tree_depth: 2}}
      )
    end

    send(view.pid, {:exmc_done, 10})

    html = render(view)
    assert html =~ "Analytic Posterior Comparison"
    assert html =~ "MCMC Mean"
    assert html =~ "Analytic Mean"
  end

  test "analytic comparison does NOT show for two_param model", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view |> element("input[value=two_param]") |> render_click()

    view
    |> form("form", %{config: %{obs: "2.0, 3.0", num_warmup: "5000", num_samples: "10"}})
    |> render_submit()

    for i <- 1..10 do
      send(
        view.pid,
        {:exmc_sample, i, %{"mu" => 2.5, "sigma" => 1.0},
         %{divergent: false, accept_prob: 0.9, tree_depth: 2}}
      )
    end

    send(view.pid, {:exmc_done, 10})

    html = render(view)
    refute html =~ "Analytic Posterior Comparison"
  end

  # ── Multi-variable handling ────────────────────────────────────

  test "hierarchical model tracks all 5 variables", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view |> element("input[value=hierarchical]") |> render_click()

    view
    |> form("form", %{config: %{obs: "1.2, 1.5, 4.5, 5.0", num_warmup: "5000", num_samples: "10"}})
    |> render_submit()

    # Send 5 samples with all 5 vars to flush
    for i <- 1..5 do
      point_map = %{
        "mu_global" => 3.0 + :rand.uniform(),
        "sigma_global" => 1.0 + :rand.uniform() * 0.5,
        "mu_a" => 1.5 + :rand.uniform(),
        "mu_b" => 4.5 + :rand.uniform(),
        "sigma_obs" => 0.5 + :rand.uniform()
      }

      send(
        view.pid,
        {:exmc_sample, i, point_map, %{divergent: false, accept_prob: 0.85, tree_depth: 3}}
      )
    end

    html = render(view)
    assert html =~ "mu_global"
    assert html =~ "sigma_global"
    assert html =~ "mu_a"
    assert html =~ "mu_b"
    assert html =~ "sigma_obs"
  end

  # ── Tensor value handling ──────────────────────────────────────

  test "Nx.Tensor values in point_map are converted to numbers", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view
    |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "10"}})
    |> render_submit()

    # Send samples with Nx tensors as values (as real sampler does)
    for i <- 1..5 do
      point_map = %{"mu" => Nx.tensor(4.0 + i * 0.1, type: :f64)}
      step_stat = %{divergent: false, accept_prob: Nx.tensor(0.9), tree_depth: Nx.tensor(2)}
      send(view.pid, {:exmc_sample, i, point_map, step_stat})
    end

    html = render(view)
    # Should render diagnostics without crashing
    assert html =~ "Diagnostics"
    assert html =~ "mu"
  end

  # ── Integration: actual sampling ───────────────────────────────

  @tag :integration
  @tag timeout: 60_000
  test "end-to-end: conjugate model samples and produces valid posterior", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # Start conjugate model with few samples
    view
    |> form("form", %{config: %{obs: "5.0, 3.0, 4.0", num_warmup: "100", num_samples: "50"}})
    |> render_submit()

    # Wait for sampling to complete (poll render until done)
    html = wait_for_done(view, 55_000)

    assert html =~ "Sample Again"
    assert html =~ "Diagnostics"
    assert html =~ "Analytic Posterior Comparison"

    # Check that latency metrics are populated
    # warmup time
    assert html =~ "ms"
    # per sample
    assert html =~ "us"
  end

  @tag :integration
  @tag timeout: 60_000
  test "end-to-end: two_param model completes without crash", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    view |> element("input[value=two_param]") |> render_click()

    view
    |> form("form", %{config: %{obs: "2.0, 3.0, 2.5", num_warmup: "100", num_samples: "30"}})
    |> render_submit()

    html = wait_for_done(view, 55_000)

    assert html =~ "Sample Again"
    assert html =~ "mu"
    assert html =~ "sigma"
  end

  # ── Button state ───────────────────────────────────────────────

  test "sample button is disabled during sampling", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # High warmup so real sampler stays in warmup (status remains :warming_up -> disabled)
    # Use render_submit result directly to avoid race with background Tasks from other tests
    html =
      view
      |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "50"}})
      |> render_submit()

    assert html =~ "cursor-not-allowed"
    assert html =~ "disabled"
  end

  test "model radio buttons are disabled during sampling", %{conn: conn} do
    {:ok, view, _html} = live(conn, "/")

    # Use render_submit result directly to avoid race with background Tasks from other tests
    html =
      view
      |> form("form", %{config: %{obs: "5.0", num_warmup: "5000", num_samples: "50"}})
      |> render_submit()

    # All radio inputs should be disabled
    assert html =~ ~r/type="radio"[^>]*disabled/
  end

  # ── Helpers ────────────────────────────────────────────────────

  defp wait_for_done(view, timeout_ms) do
    deadline = System.monotonic_time(:millisecond) + timeout_ms

    Stream.repeatedly(fn ->
      Process.sleep(500)
      render(view)
    end)
    |> Enum.find(fn html ->
      done = html =~ "Sample Again"
      timed_out = System.monotonic_time(:millisecond) > deadline
      if timed_out and not done, do: IO.puts("wait_for_done: TIMED OUT")
      done or timed_out
    end)
  end
end
