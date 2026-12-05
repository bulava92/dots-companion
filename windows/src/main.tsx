import React from "react";
import ReactDOM from "react-dom/client";
import { OverlayApp } from "./components/OverlayApp";
import { ControlCenter } from "./components/ControlCenter";
import { PetChatWindow } from "./components/PetChatWindow";
import "./styles/app.css";

const params = new URLSearchParams(window.location.search);
const view = params.get("view");

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    {view === "control" ? (
      <ControlCenter />
    ) : view === "petchat" ? (
      <PetChatWindow />
    ) : (
      <OverlayApp />
    )}
  </React.StrictMode>
);
