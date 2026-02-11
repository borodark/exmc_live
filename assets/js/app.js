import "phoenix_html"
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import topbar from "../vendor/topbar"
import TraceChart from "./hooks/trace_chart"
import HistogramChart from "./hooks/histogram_chart"
import CfdResidualChart from "./hooks/cfd_residual_chart"
import CfdLatencyChart from "./hooks/cfd_latency_chart"

let Hooks = {
  TraceChart,
  HistogramChart,
  CfdResidualChart,
  CfdLatencyChart
}

let csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
let liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: Hooks
})

topbar.config({barColors: {0: "#f59e0b"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

liveSocket.connect()
window.liveSocket = liveSocket
