const TraceChart = {
  mounted() {
    this.varName = this.el.dataset.var;
    this.allData = [];
    const canvas = this.el.querySelector("canvas");
    const ctx = canvas.getContext("2d");

    this.chart = new Chart(ctx, {
      type: "line",
      data: {
        labels: [],
        datasets: [{
          data: [],
          borderColor: "#f59e0b",
          borderWidth: 1,
          pointRadius: 0,
          tension: 0,
          fill: false
        }]
      },
      options: {
        responsive: true,
        maintainAspectRatio: false,
        animation: false,
        plugins: { legend: { display: false } },
        scales: {
          x: {
            display: true,
            ticks: { color: "#71717a", maxTicksLimit: 5, font: { size: 10 } },
            grid: { color: "#27272a" }
          },
          y: {
            display: true,
            ticks: { color: "#71717a", font: { size: 10 } },
            grid: { color: "#27272a" }
          }
        }
      }
    });

    this.handleEvent("new_samples", (payload) => {
      const newPoints = payload.points[this.varName];
      if (!newPoints) return;

      for (const val of newPoints) {
        this.allData.push(val);
      }

      this.chart.data.labels = Array.from({length: this.allData.length}, (_, i) => i + 1);
      this.chart.data.datasets[0].data = this.allData;
      this.chart.update("none");
    });

    this.handleEvent("sampling_done", (_payload) => {
      this.chart.update("none");
    });
  },

  destroyed() {
    if (this.chart) this.chart.destroy();
  }
};

export default TraceChart;
