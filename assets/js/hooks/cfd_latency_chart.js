const CfdLatencyChart = {
  mounted() {
    const canvas = this.el.querySelector("canvas")
    const ctx = canvas.getContext("2d")

    this.chart = new Chart(ctx, {
      type: "line",
      data: {
        labels: [],
        datasets: [
          {
            label: "halo_ms",
            data: [],
            borderColor: "#34d399",
            borderWidth: 1.5,
            pointRadius: 0,
            tension: 0.2,
            fill: false
          }
        ]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        animation: false,
        plugins: {
          legend: {
            display: false
          }
        },
        scales: {
          x: {
            ticks: { color: "#71717a", maxTicksLimit: 5, font: { size: 10 } },
            grid: { color: "#27272a" }
          },
          y: {
            ticks: { color: "#71717a", font: { size: 10 } },
            grid: { color: "#27272a" }
          }
        }
      }
    })

    this.handleEvent("cfd_metrics", (payload) => {
      const { iter, halo_ms } = payload
      if (halo_ms === undefined) return

      this.chart.data.labels.push(iter)
      this.chart.data.datasets[0].data.push(halo_ms)

      if (this.chart.data.labels.length > 200) {
        this.chart.data.labels.shift()
        this.chart.data.datasets[0].data.shift()
      }

      this.chart.update("none")
    })
  },

  destroyed() {
    if (this.chart) this.chart.destroy()
  }
}

export default CfdLatencyChart
