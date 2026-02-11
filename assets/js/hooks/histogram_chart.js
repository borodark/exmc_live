const HistogramChart = {
  mounted() {
    this.varName = this.el.dataset.var;
    this.allData = [];
    const canvas = this.el.querySelector("canvas");
    const ctx = canvas.getContext("2d");

    this.chart = new Chart(ctx, {
      type: "bar",
      data: {
        labels: [],
        datasets: [{
          data: [],
          backgroundColor: "rgba(245, 158, 11, 0.6)",
          borderColor: "#f59e0b",
          borderWidth: 1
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
            ticks: { color: "#71717a", maxTicksLimit: 6, font: { size: 10 } },
            grid: { display: false }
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

      this.rebinAndUpdate();
    });

    this.handleEvent("sampling_done", (_payload) => {
      this.rebinAndUpdate();
    });
  },

  rebinAndUpdate() {
    if (this.allData.length < 2) return;

    const data = this.allData;
    const min = Math.min(...data);
    const max = Math.max(...data);
    const nBins = 30;
    const range = max - min || 1;
    const binWidth = range / nBins;

    const counts = new Array(nBins).fill(0);
    for (const val of data) {
      let bin = Math.floor((val - min) / binWidth);
      if (bin >= nBins) bin = nBins - 1;
      if (bin < 0) bin = 0;
      counts[bin]++;
    }

    const labels = counts.map((_, i) => (min + (i + 0.5) * binWidth).toFixed(2));

    this.chart.data.labels = labels;
    this.chart.data.datasets[0].data = counts;
    this.chart.update("none");
  },

  destroyed() {
    if (this.chart) this.chart.destroy();
  }
};

export default HistogramChart;
