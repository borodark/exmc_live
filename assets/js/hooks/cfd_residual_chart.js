const CfdResidualChart = {
  mounted() {
    this.points = []
    const canvas = this.el.querySelector("canvas")
    const ctx = canvas.getContext("2d")

    this.chart = new Chart(ctx, {
      type: "line",
      data: {
        labels: [],
        datasets: [
          {
            label: "U",
            data: [],
            borderColor: "#f59e0b",
            borderWidth: 1.5,
            pointRadius: 0,
            tension: 0.2
          },
          {
            label: "p",
            data: [],
            borderColor: "#38bdf8",
            borderWidth: 1.5,
            pointRadius: 0,
            tension: 0.2
          }
        ]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        animation: false,
        plugins: {
          legend: {
            display: true,
            labels: { color: "#e4e4e7", boxWidth: 12, boxHeight: 4 }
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
      const { iter, residuals } = payload
      if (!residuals) return

      this.chart.data.labels.push(iter)
      this.chart.data.datasets[0].data.push(residuals.U)
      this.chart.data.datasets[1].data.push(residuals.p)

      if (this.chart.data.labels.length > 200) {
        this.chart.data.labels.shift()
        this.chart.data.datasets.forEach((d) => d.data.shift())
      }

      this.chart.update("none")
    })
  },

  destroyed() {
    if (this.chart) this.chart.destroy()
  }
}

export default CfdResidualChart
