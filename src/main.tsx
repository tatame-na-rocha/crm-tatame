import { createRoot } from "react-dom/client";
import { HashRouter } from "react-router-dom";
import "./style.css";
import App from "./App";
import { AuthGate } from "./auth";
import { ToastBox } from "./ui";
createRoot(document.getElementById("root")!).render(<HashRouter><ToastBox><AuthGate><App /></AuthGate></ToastBox></HashRouter>);
