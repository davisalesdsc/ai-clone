"""Janela do Meu Clonador (sem navegador)."""
import queue
import shutil
import tempfile
import threading
import tkinter as tk
import traceback
from pathlib import Path
from tkinter import filedialog, messagebox, simpledialog, ttk

import sounddevice as sd
import soundfile as sf

import motor

TAXA = 44100


class App(ttk.Frame):
    def __init__(self, raiz):
        super().__init__(raiz, padding=16)
        self.raiz, self.fila = raiz, queue.Queue()
        self.fluxo, self.blocos, self.gravacao, self.resultado = None, [], None, None
        self.ocupado = False
        self.grid(sticky="nsew")
        raiz.title("Meu Clonador")
        raiz.resizable(False, False)

        ttk.Label(self, text="1. Voz").grid(row=0, column=0, sticky="w")
        self.voz = ttk.Combobox(self, state="readonly", width=28)
        self.voz.grid(row=0, column=1, sticky="we", padx=8)
        ttk.Button(self, text="Adicionar arquivos…", command=self.adicionar).grid(row=0, column=2, sticky="we")

        ttk.Label(self, text="2. Sua interpretação").grid(row=1, column=0, sticky="w", pady=(12, 0))
        self.botao_gravar = ttk.Button(self, text="● Gravar", command=self.gravar)
        self.botao_gravar.grid(row=1, column=1, sticky="we", padx=8, pady=(12, 0))
        ttk.Button(self, text="Usar um arquivo…", command=self.abrir).grid(row=1, column=2, sticky="we", pady=(12, 0))
        self.info_gravacao = ttk.Label(self, text="Nada gravado ainda.")
        self.info_gravacao.grid(row=2, column=1, sticky="w", padx=8)
        ttk.Button(self, text="▶ Ouvir", command=lambda: self.tocar(self.gravacao)).grid(row=2, column=2, sticky="we")

        ajustes = ttk.LabelFrame(self, text="Ajustes", padding=8)
        ajustes.grid(row=3, column=0, columnspan=3, sticky="we", pady=12)
        self.clareza = self.controle(ajustes, 0, "Clareza da pronúncia", 0.3, 2.0, 1.3, 1)
        self.forca = self.controle(ajustes, 1, "Força da voz de destino", 0.3, 1.5, 0.7, 1)
        self.passos = self.controle(ajustes, 2, "Qualidade (passos)", 8, 50, 25, 0)
        self.segundos = self.controle(ajustes, 3, "Segundos de amostra", 5, 24, 20, 0)
        ttk.Label(ajustes, text="Variação").grid(row=4, column=0, sticky="w")
        self.variacao = tk.IntVar(value=1)
        ttk.Spinbox(ajustes, from_=1, to=999, textvariable=self.variacao, width=6).grid(row=4, column=1, sticky="w")

        self.botao_converter = ttk.Button(self, text="Converter", command=self.converter)
        self.botao_converter.grid(row=4, column=0, columnspan=3, sticky="we")
        self.barra = ttk.Progressbar(self, maximum=100)
        self.barra.grid(row=5, column=0, columnspan=3, sticky="we", pady=8)
        self.status = ttk.Label(self, text="Pronto.", wraplength=520)
        self.status.grid(row=6, column=0, columnspan=3, sticky="w")
        ttk.Button(self, text="▶ Ouvir resultado", command=lambda: self.tocar(self.resultado)).grid(
            row=7, column=1, sticky="we", padx=8, pady=(8, 0))
        ttk.Button(self, text="Salvar como…", command=self.salvar).grid(row=7, column=2, sticky="we", pady=(8, 0))

        self.atualizar_vozes()
        self.after(100, self.ler_fila)

    def controle(self, pai, linha, texto, minimo, maximo, inicial, casas):
        ttk.Label(pai, text=texto).grid(row=linha, column=0, sticky="w")
        valor = tk.DoubleVar(value=inicial)
        mostra = ttk.Label(pai, text=f"{inicial:.{casas}f}", width=5)

        def mudou(v):
            valor.set(round(float(v), casas))
            mostra.config(text=f"{float(v):.{casas}f}")

        ttk.Scale(pai, from_=minimo, to=maximo, value=inicial, length=280, command=mudou).grid(
            row=linha, column=1, padx=8)
        mostra.grid(row=linha, column=2)
        return valor

    def atualizar_vozes(self, escolher=None):
        vozes = motor.listar_vozes()
        self.voz["values"] = vozes
        if escolher or (vozes and not self.voz.get()):
            self.voz.set(escolher or vozes[0])

    def adicionar(self):
        arquivos = filedialog.askopenfilenames(title="Áudios da voz de destino")
        if not arquivos:
            return
        nome = simpledialog.askstring("Nome da voz", "Nome (repita um nome para somar arquivos):",
                                      initialvalue=self.voz.get(), parent=self.raiz)
        if nome is None:
            return
        try:
            self.atualizar_vozes(motor.salvar_voz(arquivos, nome))
            self.status.config(text=f"{len(arquivos)} arquivo(s) adicionados.")
        except Exception as e:
            messagebox.showerror("Meu Clonador", str(e))

    def gravar(self):
        if self.fluxo is None:
            self.blocos = []
            try:
                self.fluxo = sd.InputStream(samplerate=TAXA, channels=1,
                                            callback=lambda d, *a: self.blocos.append(d.copy()))
                self.fluxo.start()
            except Exception as e:
                self.fluxo = None
                messagebox.showerror("Meu Clonador", f"Não consegui usar o microfone: {e}")
                return
            self.botao_gravar.config(text="■ Parar")
            self.info_gravacao.config(text="Gravando…")
            return
        self.fluxo.stop()
        self.fluxo.close()
        self.fluxo = None
        self.botao_gravar.config(text="● Gravar")
        import numpy as np
        onda = np.concatenate(self.blocos) if self.blocos else np.zeros((0, 1))
        if len(onda) < TAXA // 2 or float(np.abs(onda).max()) < 0.005:
            self.info_gravacao.config(text="Gravação vazia: confira o microfone em Preferências > Segurança.")
            return
        self.gravacao = str(Path(tempfile.mkdtemp()) / "gravacao.wav")
        sf.write(self.gravacao, onda, TAXA)
        self.info_gravacao.config(text=f"Gravado: {len(onda) / TAXA:.1f} s")

    def abrir(self):
        arquivo = filedialog.askopenfilename(title="Sua interpretação")
        if arquivo:
            self.gravacao = arquivo
            self.info_gravacao.config(text=Path(arquivo).name)

    def tocar(self, arquivo):
        if not arquivo:
            return
        try:
            dados, taxa = sf.read(arquivo, dtype="float32")
        except Exception:
            import librosa
            dados, taxa = librosa.load(arquivo, sr=None)
        sd.play(dados, taxa)

    def converter(self):
        if self.ocupado or self.fluxo is not None:
            return
        if not self.voz.get() or not self.gravacao:
            messagebox.showinfo("Meu Clonador", "Escolha uma voz e grave a sua interpretação primeiro.")
            return
        try:
            ajustes = dict(passos=self.passos.get(), segundos=self.segundos.get(), forca=self.forca.get(),
                           clareza=self.clareza.get(), variacao=self.variacao.get())
        except tk.TclError:
            messagebox.showinfo("Meu Clonador", "A variação precisa ser um número.")
            return
        gravacao, voz = self.gravacao, self.voz.get()
        self.ocupado = True
        self.botao_converter.state(["disabled"])
        self.barra["value"] = 0
        self.status.config(text="Preparando… na primeira vez baixa os modelos (alguns GB).")

        def trabalho():
            try:
                saida = motor.converter(gravacao, voz, progresso=lambda i, n: self.fila.put(("passo", i, n)),
                                        **ajustes)
                self.fila.put(("fim", *saida))
            except Exception as e:
                traceback.print_exc()
                self.fila.put(("erro", str(e)))

        threading.Thread(target=trabalho, daemon=True).start()

    def ler_fila(self):
        while not self.fila.empty():
            tipo, *dados = self.fila.get()
            if tipo == "passo":
                self.barra["value"] = 100 * dados[0] / dados[1]
                self.status.config(text=f"Convertendo: passo {dados[0]} de {dados[1]}")
                continue
            self.ocupado = False
            self.botao_converter.state(["!disabled"])
            if tipo == "fim":
                self.resultado, resumo = dados
                self.barra["value"] = 100
                self.status.config(text=resumo)
                self.tocar(self.resultado)
            else:
                self.status.config(text="Deu erro.")
                messagebox.showerror("Meu Clonador", dados[0])
        self.after(100, self.ler_fila)

    def salvar(self):
        if not self.resultado:
            return
        destino = filedialog.asksaveasfilename(defaultextension=".wav", initialfile=Path(self.resultado).name)
        if destino:
            shutil.copy(self.resultado, destino)


if __name__ == "__main__":
    raiz = tk.Tk()
    App(raiz)
    raiz.mainloop()
