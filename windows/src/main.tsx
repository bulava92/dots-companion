import React from "react";
import ReactDOM from "react-dom/client";
import { OverlayApp } from "./components/OverlayApp";
import { ControlCenter } from "./components/ControlCenter";
import "./styles/app.css";

const params = new URLSearchParams(window.location.search);
const isControl = params.get("view") === "control";

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>{isControl ? <ControlCenter /> : <OverlayApp />}</React.StrictMode>
);
