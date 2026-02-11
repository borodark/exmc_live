defmodule ExmcLive.Models do
  @moduledoc """
  Preset Bayesian models for live inference demos.
  """

  alias Exmc.Builder

  @doc """
  Build a model by type. Returns {ir, init_values, var_names, model_info}.

  model_info is a map with :name, :description, and optionally :analytic
  for computing the analytic posterior (conjugate model only).
  """
  def build(type, obs_values)

  def build(:conjugate, obs_values) do
    obs_tensor = Nx.tensor(obs_values, type: :f64)

    ir = Builder.new_ir()
    ir = Builder.rv(ir, "mu", Exmc.Dist.Normal, %{mu: Nx.tensor(0.0), sigma: Nx.tensor(10.0)})
    ir = Builder.rv(ir, "x", Exmc.Dist.Normal, %{mu: "mu", sigma: Nx.tensor(1.0)})
    ir = Builder.obs(ir, "x_obs", "x", obs_tensor)

    init = %{"mu" => Nx.tensor(Enum.sum(obs_values) / max(length(obs_values), 1), type: :f64)}

    # Analytic posterior: Normal-Normal conjugate
    # Prior: mu ~ N(0, 10^2), Likelihood: x_i ~ N(mu, 1)
    # Posterior: mu | x ~ N(post_mu, post_sigma^2)
    n = length(obs_values)
    x_bar = Enum.sum(obs_values) / max(n, 1)
    prior_var = 100.0
    post_var = 1.0 / (n + 1.0 / prior_var)
    post_mu = post_var * (n * x_bar)
    post_sigma = :math.sqrt(post_var)

    info = %{
      name: "Conjugate Normal-Normal",
      description: "mu ~ N(0, 10), x|mu ~ N(mu, 1). Analytic posterior available.",
      analytic: %{mu: %{mean: post_mu, std: post_sigma}}
    }

    {ir, init, ["mu"], info}
  end

  def build(:two_param, obs_values) do
    obs_tensor = Nx.tensor(obs_values, type: :f64)

    ir = Builder.new_ir()
    ir = Builder.rv(ir, "mu", Exmc.Dist.Normal, %{mu: Nx.tensor(0.0), sigma: Nx.tensor(10.0)})
    ir = Builder.rv(ir, "sigma", Exmc.Dist.Exponential, %{lambda: Nx.tensor(1.0)})
    ir = Builder.rv(ir, "x", Exmc.Dist.Normal, %{mu: "mu", sigma: "sigma"})
    ir = Builder.obs(ir, "x_obs", "x", obs_tensor)

    x_bar = Enum.sum(obs_values) / max(length(obs_values), 1)

    init = %{
      "mu" => Nx.tensor(x_bar, type: :f64),
      "sigma" => Nx.tensor(1.0, type: :f64)
    }

    info = %{
      name: "Two-Parameter Normal",
      description: "mu ~ N(0, 10), sigma ~ Exp(1), x ~ N(mu, sigma). 2 free RVs."
    }

    {ir, init, ["mu", "sigma"], info}
  end

  def build(:hierarchical, obs_values) do
    n = length(obs_values)
    mid = div(n, 2)
    {group_a, group_b} = Enum.split(obs_values, mid)

    group_a_tensor = Nx.tensor(group_a, type: :f64)
    group_b_tensor = Nx.tensor(group_b, type: :f64)

    ir = Builder.new_ir()

    ir =
      Builder.rv(ir, "mu_global", Exmc.Dist.Normal, %{mu: Nx.tensor(0.0), sigma: Nx.tensor(10.0)})

    ir = Builder.rv(ir, "sigma_global", Exmc.Dist.Exponential, %{lambda: Nx.tensor(1.0)})
    ir = Builder.rv(ir, "mu_a", Exmc.Dist.Normal, %{mu: "mu_global", sigma: "sigma_global"})
    ir = Builder.rv(ir, "mu_b", Exmc.Dist.Normal, %{mu: "mu_global", sigma: "sigma_global"})
    ir = Builder.rv(ir, "sigma_obs", Exmc.Dist.Exponential, %{lambda: Nx.tensor(1.0)})
    ir = Builder.rv(ir, "y_a", Exmc.Dist.Normal, %{mu: "mu_a", sigma: "sigma_obs"})
    ir = Builder.obs(ir, "obs_a", "y_a", group_a_tensor)
    ir = Builder.rv(ir, "y_b", Exmc.Dist.Normal, %{mu: "mu_b", sigma: "sigma_obs"})
    ir = Builder.obs(ir, "obs_b", "y_b", group_b_tensor)

    x_bar = Enum.sum(obs_values) / max(n, 1)

    init = %{
      "mu_global" => Nx.tensor(x_bar, type: :f64),
      "sigma_global" => Nx.tensor(1.0, type: :f64),
      "mu_a" => Nx.tensor(x_bar, type: :f64),
      "mu_b" => Nx.tensor(x_bar, type: :f64),
      "sigma_obs" => Nx.tensor(1.0, type: :f64)
    }

    info = %{
      name: "Hierarchical Normal",
      description: "5 RVs: mu_global, sigma_global, mu_a, mu_b, sigma_obs. Two-group hierarchy."
    }

    {ir, init, ["mu_global", "sigma_global", "mu_a", "mu_b", "sigma_obs"], info}
  end

  @doc """
  Default observation values for each model type.
  """
  def default_obs(:conjugate), do: "5.0, 3.0, 4.0, 6.0, 5.5"
  def default_obs(:two_param), do: "2.1, 3.5, 2.8, 4.1, 3.2, 2.9"
  def default_obs(:hierarchical), do: "1.2, 1.5, 1.8, 1.1, 4.5, 5.0, 4.8, 5.2"
end
