defmodule ExmcLive.ModelsTest do
  use ExUnit.Case

  alias ExmcLive.Models

  describe "build/2" do
    test "conjugate model returns IR with 1 free RV" do
      {ir, init, var_names, info} = Models.build(:conjugate, [5.0, 3.0, 4.0])

      assert %Exmc.IR{} = ir
      assert Map.has_key?(init, "mu")
      assert var_names == ["mu"]
      assert info.name == "Conjugate Normal-Normal"
      assert Map.has_key?(info, :analytic)
      assert is_float(info.analytic.mu.mean)
      assert is_float(info.analytic.mu.std)
    end

    test "two_param model returns IR with 2 free RVs" do
      {ir, init, var_names, info} = Models.build(:two_param, [2.0, 3.0])

      assert %Exmc.IR{} = ir
      assert Map.has_key?(init, "mu")
      assert Map.has_key?(init, "sigma")
      assert var_names == ["mu", "sigma"]
      assert info.name == "Two-Parameter Normal"
    end

    test "hierarchical model returns IR with 5 free RVs" do
      {ir, init, var_names, info} = Models.build(:hierarchical, [1.0, 2.0, 3.0, 4.0])

      assert %Exmc.IR{} = ir
      assert length(var_names) == 5
      assert "mu_global" in var_names
      assert "sigma_obs" in var_names
      assert Map.has_key?(init, "mu_global")
      assert Map.has_key?(init, "sigma_global")
      assert info.name == "Hierarchical Normal"
    end

    test "conjugate analytic posterior is correct" do
      obs = [5.0, 3.0, 4.0]
      {_ir, _init, _vars, info} = Models.build(:conjugate, obs)

      # Prior: N(0, 100), Likelihood: N(mu, 1) with n=3 obs
      # post_var = 1 / (3 + 1/100) = 1/3.01 ≈ 0.3322
      # post_mu = post_var * 3 * 4.0 = 0.3322 * 12 ≈ 3.987
      assert_in_delta info.analytic.mu.mean, 4.0, 0.1
      assert info.analytic.mu.std > 0
    end
  end

  describe "default_obs/1" do
    test "returns defaults for each model type" do
      assert is_binary(Models.default_obs(:conjugate))
      assert is_binary(Models.default_obs(:two_param))
      assert is_binary(Models.default_obs(:hierarchical))
    end
  end
end
