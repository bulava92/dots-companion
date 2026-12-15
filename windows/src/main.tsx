import React from "react";
import ReactDOM from "react-dom/client";
import { OverlayApp } from "./components/OverlayApp";
import { ControlCenter } from "./components/ControlCenter";
import { PetChatWindow } from "./components/PetChatWindow";
import { PetShelfWindow } from "./components/PetShelfWindow";
import { AIQuickAskWindow } from "./components/AIQuickAskWindow";
import "./styles/app.css";
import "./styles/ai-shelf-extras.css";

const params = new URLSearchParams(window.location.search);
const view = params.get("view");

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>
    {view === "control" ? (
      <ControlCenter />
    ) : view === "petchat" ? (
      <PetChatWindow />
    ) : view === "shelf" ? (
      <PetShelfWindow />
    ) : view === "aiask" ? (
      <AIQuickAskWindow />
    ) : (
      <OverlayApp />
    )}
  </React.StrictMode>
);
