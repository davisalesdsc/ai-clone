"""Janela do Meu Clonador (sem navegador)."""
import queue
import shutil
import sys
import tempfile
import threading
import time
import tkinter as tk
import traceback
from pathlib import Path
from tkinter import filedialog

import customtkinter as ctk
import librosa
import numpy as np
import sounddevice as sd
import soundfile as sf

import motor

TAXA = 44100
# Coral é sempre a sua voz; amarelo é sempre a voz clonada.
FUNDO, LATERAL, PAINEL, REALCE = "#10292D", "#0B2024", "#18383D", "#22494F"
TEXTO, SUAVE, APAGADO = "#F4ECDD", "#9DB5B3", "#33585D"
SUA, CLONE, CLONE_CLARO = "#FF8262", "#F5C658", "#FFD87F"
FONTE = "Avenir Next" if sys.platform == "darwin" else "DejaVu Sans"


def fonte(tamanho, peso="normal"):
    return ctk.CTkFont(family=FONTE, size=tamanho, weight=peso)


def tempo(segundos):
    return f"{int(segundos // 60)}:{int(segundos % 60):02d}"


class Onda(tk.Canvas):
    """Onda sonora em barras. Mostra o áudio, a gravação ao vivo ou o progresso."""
    PASSO = 6

    def __init__(self, pai, cor, altura=92):
        super().__init__(pai, height=altura, bg=PAINEL, highlightthickness=0)
        self.cor, self.picos, self.parte = cor, None, None
        self.bind("<Configure>", lambda e: self.desenhar())

    def mostrar(self, dados=None, parte=None):
        """parte: fração já tocada ou convertida; None pinta tudo."""
        self.picos, self.parte = dados, parte
        self.desenhar()

    def andar(self, parte):
        self.parte = parte
        self.desenhar()

    def desenhar(self):
        self.delete("all")
        largura, altura = self.winfo_width(), self.winfo_height()
        n = max(1, largura // self.PASSO)
        if self.picos is None or len(self.picos) == 0:
            alturas = 0.10 + 0.10 * np.abs(np.sin(np.arange(n) * 0.35) * np.sin(np.arange(n) * 0.08))
            vazio = self.parte is None
        else:
            alturas = np.interp(np.linspace(0, len(self.picos) - 1, n), np.arange(len(self.picos)), self.picos)
            vazio = False
        limite = n if self.parte is None else self.parte * n
        for i, a in enumerate(alturas):
            meia = max(1.5, float(a) * (altura / 2 - 4))
            x = i * self.PASSO + 3
            cor = APAGADO if vazio or i >= limite else self.cor
            self.create_line(x, altura / 2 - meia, x, altura / 2 + meia, fill=cor, width=3, capstyle="round")


def picos(onda, n=240):
    if len(onda) == 0:
        return None
    p = np.array([np.abs(b).max() if len(b) else 0 for b in np.array_split(onda, n)])
    return p / (p.max() + 1e-9)


class App(ctk.CTkFrame):
    def __init__(self, raiz):
        super().__init__(raiz, fg_color=FUNDO, corner_radius=0)
        self.raiz, self.fila = raiz, queue.Queue()
        self.fluxo, self.blocos = None, []
        self.gravacao = self.resultado = self.voz = None
        self.audios, self.tocando, self.ocupado, self.inicio = {}, None, False, 0
        raiz.title("Meu Clonador")
        raiz.configure(fg_color=FUNDO)
        raiz.geometry("940x640")
        raiz.minsize(860, 600)
        self.pack(fill="both", expand=True)
        self.columnconfigure(1, weight=1)
        self.rowconfigure(0, weight=1)
        self.montar_lateral()
        self.montar_principal()
        self.atualizar_vozes()
        self.after(60, self.pulso)

    # ---------- construção ----------
    def montar_lateral(self):
        lado = ctk.CTkFrame(self, fg_color=LATERAL, corner_radius=0, width=224)
        lado.grid(row=0, column=0, sticky="ns")
        lado.pack_propagate(False)
        ctk.CTkLabel(lado, text="Meu Clonador", font=fonte(21, "bold"), text_color=TEXTO).pack(
            anchor="w", padx=20, pady=(26, 22))
        ctk.CTkLabel(lado, text="Vozes", font=fonte(13), text_color=SUAVE).pack(anchor="w", padx=20)
        self.lista = ctk.CTkScrollableFrame(lado, fg_color="transparent", scrollbar_button_color=LATERAL,
                                            scrollbar_button_hover_color=REALCE)
        self.lista.pack(fill="both", expand=True, padx=8, pady=4)
        ctk.CTkButton(lado, text="Adicionar voz", height=38, corner_radius=10, font=fonte(14), fg_color=PAINEL,
                      hover_color=REALCE, text_color=TEXTO, command=self.adicionar).pack(
            fill="x", padx=16, pady=(4, 18))

    def cartao(self, linha, titulo, cor):
        c = ctk.CTkFrame(self.area, fg_color=PAINEL, corner_radius=16)
        c.grid(row=linha, column=0, sticky="nsew")
        c.columnconfigure(0, weight=1)
        c.rowconfigure(1, weight=1)
        rotulo = ctk.CTkLabel(c, text=titulo, font=fonte(17, "bold"), text_color=TEXTO)
        rotulo.grid(row=0, column=0, sticky="w", padx=20, pady=(14, 0))
        relogio = ctk.CTkLabel(c, text="", font=fonte(13), text_color=SUAVE)
        relogio.grid(row=0, column=1, sticky="e", padx=20, pady=(14, 0))
        onda = Onda(c, cor)
        onda.grid(row=1, column=0, columnspan=2, sticky="nsew", padx=20, pady=6)
        pe = ctk.CTkFrame(c, fg_color="transparent")
        pe.grid(row=2, column=0, columnspan=2, sticky="we", padx=16, pady=(0, 14))
        return rotulo, relogio, onda, pe

    def discreto(self, pai, texto, comando, largura=104):
        return ctk.CTkButton(pai, text=texto, width=largura, height=36, corner_radius=10, font=fonte(14),
                             fg_color=REALCE, hover_color=APAGADO, text_color=TEXTO,
                             text_color_disabled="#6E8E8E", command=comando)

    def montar_principal(self):
        self.area = ctk.CTkFrame(self, fg_color="transparent")
        self.area.grid(row=0, column=1, sticky="nsew", padx=22, pady=20)
        self.area.columnconfigure(0, weight=1)
        self.area.rowconfigure((0, 2), weight=1)

        _, self.relogio_sua, self.onda_sua, pe = self.cartao(0, "Sua interpretação", SUA)
        self.botao_gravar = ctk.CTkButton(pe, text="Gravar", width=124, height=36, corner_radius=10,
                                          font=fonte(14, "bold"), fg_color=SUA, hover_color="#FF9C82",
                                          text_color="#2B0F08", command=self.gravar)
        self.botao_gravar.pack(side="left", padx=4)
        self.ouvir_sua = self.discreto(pe, "Ouvir", lambda: self.tocar("sua"))
        self.ouvir_sua.pack(side="left", padx=4)
        self.discreto(pe, "Abrir arquivo", self.abrir, 124).pack(side="right", padx=4)

        meio = ctk.CTkFrame(self.area, fg_color="transparent")
        meio.grid(row=1, column=0, sticky="we", pady=12)
        meio.columnconfigure(0, weight=1)
        self.botao_converter = ctk.CTkButton(meio, text="Converter", height=46, corner_radius=12,
                                             font=fonte(16, "bold"), fg_color=CLONE, hover_color=CLONE_CLARO,
                                             text_color="#2A1E00", text_color_disabled="#6B5A2A",
                                             command=self.converter)
        self.botao_converter.grid(row=0, column=0, sticky="we")
        passo = ctk.CTkFrame(meio, fg_color=PAINEL, corner_radius=12, height=46)
        passo.grid(row=0, column=1, padx=(10, 0))
        ctk.CTkLabel(passo, text="Variação", font=fonte(13), text_color=SUAVE).pack(side="left", padx=(14, 6))
        self.variacao = 1
        for texto, soma in (("−", -1), ("+", 1)):
            if soma == 1:
                self.rotulo_variacao = ctk.CTkLabel(passo, text="1", width=28, font=fonte(15, "bold"),
                                                    text_color=TEXTO)
                self.rotulo_variacao.pack(side="left")
            ctk.CTkButton(passo, text=texto, width=34, height=34, corner_radius=8, font=fonte(17),
                          fg_color="transparent", hover_color=REALCE, text_color=TEXTO,
                          command=lambda s=soma: self.mudar_variacao(s)).pack(side="left", padx=3, pady=6)
        self.botao_ajustes = ctk.CTkButton(meio, text="Ajustes", width=92, height=46, corner_radius=12,
                                           font=fonte(14), fg_color=PAINEL, hover_color=REALCE, text_color=TEXTO,
                                           command=self.alternar_ajustes)
        self.botao_ajustes.grid(row=0, column=2, padx=(10, 0))

        self.ajustes = ctk.CTkFrame(meio, fg_color=PAINEL, corner_radius=16)
        self.ajustes.columnconfigure((0, 1), weight=1, uniform="a")
        self.clareza = self.controle(0, 0, "Clareza da pronúncia", 0.3, 2.0, 1.3, 1)
        self.forca = self.controle(0, 1, "Força da voz clonada", 0.3, 1.5, 0.7, 1)
        self.passos = self.controle(1, 0, "Qualidade (mais lento)", 8, 50, 25, 0)
        self.segundos = self.controle(1, 1, "Segundos de amostra", 5, 24, 20, 0)

        self.titulo_clone, self.relogio_clone, self.onda_clone, pe = self.cartao(2, "Voz clonada", CLONE)
        self.ouvir_clone = self.discreto(pe, "Ouvir", lambda: self.tocar("clone"))
        self.ouvir_clone.pack(side="left", padx=4)
        self.botao_salvar = self.discreto(pe, "Salvar áudio", self.salvar, 124)
        self.botao_salvar.pack(side="right", padx=4)
        for b in (self.ouvir_sua, self.ouvir_clone, self.botao_salvar):
            b.configure(state="disabled")

        self.status = ctk.CTkLabel(self.area, text="", font=fonte(13), text_color=SUAVE, anchor="w",
                                   justify="left", wraplength=640)
        self.status.grid(row=3, column=0, sticky="we", padx=4, pady=(10, 0))

    def controle(self, linha, coluna, texto, minimo, maximo, inicial, casas):
        q = ctk.CTkFrame(self.ajustes, fg_color="transparent")
        q.grid(row=linha, column=coluna, sticky="we", padx=18, pady=(10, 12))
        q.columnconfigure(0, weight=1)
        ctk.CTkLabel(q, text=texto, font=fonte(13), text_color=SUAVE).grid(row=0, column=0, sticky="w")
        mostra = ctk.CTkLabel(q, text=f"{inicial:.{casas}f}", font=fonte(13, "bold"), text_color=TEXTO)
        mostra.grid(row=0, column=1, sticky="e")
        valor = tk.DoubleVar(value=inicial)
        divisoes = round((maximo - minimo) * 10 ** casas)
        ctk.CTkSlider(q, from_=minimo, to=maximo, number_of_steps=divisoes, variable=valor, height=16,
                      fg_color=APAGADO, progress_color=CLONE, button_color=TEXTO, button_hover_color="#FFFFFF",
                      command=lambda v: mostra.configure(text=f"{v:.{casas}f}")).grid(
            row=1, column=0, columnspan=2, sticky="we")
        return valor

    # ---------- vozes ----------
    def atualizar_vozes(self, escolher=None):
        vozes = motor.listar_vozes()
        self.voz = escolher or self.voz or (vozes[0] if vozes else None)
        for w in self.lista.winfo_children():
            w.destroy()
        for nome in vozes:
            ativa = nome == self.voz
            ctk.CTkButton(self.lista, text=nome, anchor="w", height=36, corner_radius=9,
                          font=fonte(14, "bold" if ativa else "normal"),
                          fg_color=CLONE if ativa else "transparent",
                          hover_color=CLONE_CLARO if ativa else PAINEL,
                          text_color="#2A1E00" if ativa else TEXTO,
                          command=lambda n=nome: self.atualizar_vozes(n)).pack(fill="x", pady=2)
        if not self.ocupado:
            self.titulo_clone.configure(text=f"Na voz de {self.voz}" if self.voz else "Voz clonada")
            if not self.voz:
                self.avisar("Comece adicionando uma voz: escolha um ou mais áudios limpos, só com ela falando.")
            elif not self.gravacao:
                self.avisar("Grave a sua interpretação com a emoção que você quer ouvir.")

    def adicionar(self):
        arquivos = filedialog.askopenfilenames(title="Áudios da voz")
        if not arquivos:
            return
        nome = ctk.CTkInputDialog(title="Adicionar voz", text="Nome da voz\n(repita um nome para somar arquivos)",
                                  fg_color=FUNDO, button_fg_color=CLONE, button_hover_color=CLONE_CLARO,
                                  button_text_color="#2A1E00", font=fonte(14)).get_input()
        if nome is None:
            return
        try:
            nome = motor.salvar_voz(arquivos, nome)
        except Exception as e:
            self.avisar(str(e), erro=True)
            return
        self.atualizar_vozes(nome)

    # ---------- gravação ----------
    def gravar(self):
        if self.fluxo is not None:
            self.parar_gravacao()
            return
        self.parar_som()
        self.blocos = []
        try:
            self.fluxo = sd.InputStream(samplerate=TAXA, channels=1,
                                        callback=lambda d, *a: self.blocos.append(d[:, 0].copy()))
            self.fluxo.start()
        except Exception as e:
            self.fluxo = None
            self.avisar(f"Não consegui usar o microfone: {e}", erro=True)
            return
        self.botao_gravar.configure(text="Parar")
        self.avisar("Gravando. Clique em Parar quando terminar.")

    def parar_gravacao(self):
        self.fluxo.stop()
        self.fluxo.close()
        self.fluxo = None
        self.botao_gravar.configure(text="Gravar")
        onda = np.concatenate(self.blocos) if self.blocos else np.zeros(0, np.float32)
        if len(onda) < TAXA // 2 or float(np.abs(onda).max()) < 0.005:
            self.onda_sua.mostrar()
            self.relogio_sua.configure(text="")
            self.gravacao = None
            self.ouvir_sua.configure(state="disabled")
            self.avisar("Não chegou som do microfone. Libere o Meu Clonador em Preferências do Sistema, "
                        "Segurança e Privacidade, Microfone.", erro=True)
            return
        caminho = str(Path(tempfile.mkdtemp()) / "gravacao.wav")
        sf.write(caminho, onda, TAXA)
        self.usar_gravacao(caminho)

    def abrir(self):
        caminho = filedialog.askopenfilename(title="Sua interpretação")
        if caminho:
            self.usar_gravacao(caminho)

    def usar_gravacao(self, caminho):
        try:
            self.carregar("sua", caminho)
        except Exception as e:
            self.avisar(f"Não consegui abrir esse áudio: {e}", erro=True)
            return
        self.gravacao = caminho
        self.ouvir_sua.configure(state="normal")
        self.avisar("Pronto para converter." if self.voz else "Agora adicione uma voz para converter.")

    # ---------- som ----------
    def lado(self, qual):
        return ((self.onda_sua, self.relogio_sua, self.ouvir_sua) if qual == "sua"
                else (self.onda_clone, self.relogio_clone, self.ouvir_clone))

    def carregar(self, qual, caminho):
        dados, taxa = librosa.load(caminho, sr=None, mono=True)
        if len(dados) == 0:
            raise ValueError("o arquivo está vazio")
        self.audios[qual] = (dados, taxa)
        onda, relogio, _ = self.lado(qual)
        onda.mostrar(picos(dados))
        relogio.configure(text=tempo(len(dados) / taxa))

    def tocar(self, qual):
        era = self.tocando
        self.parar_som()
        if (era and era[0] == qual) or qual not in self.audios or self.fluxo is not None:
            return
        dados, taxa = self.audios[qual]
        try:
            sd.play(dados, taxa)
        except Exception as e:
            self.avisar(f"Não consegui tocar o áudio: {e}", erro=True)
            return
        self.tocando = (qual, time.time(), len(dados) / taxa)
        self.lado(qual)[2].configure(text="Parar")

    def parar_som(self):
        if self.tocando:
            sd.stop()
            onda, relogio, botao = self.lado(self.tocando[0])
            onda.andar(None)
            relogio.configure(text=tempo(self.tocando[2]))
            botao.configure(text="Ouvir")
            self.tocando = None

    # ---------- conversão ----------
    def mudar_variacao(self, soma):
        self.variacao = max(1, self.variacao + soma)
        self.rotulo_variacao.configure(text=str(self.variacao))

    def alternar_ajustes(self):
        if self.ajustes.winfo_ismapped():
            self.ajustes.grid_forget()
            self.botao_ajustes.configure(fg_color=PAINEL)
        else:
            self.ajustes.grid(row=1, column=0, columnspan=3, sticky="we", pady=(10, 0))
            self.botao_ajustes.configure(fg_color=REALCE)

    def converter(self):
        if self.ocupado or self.fluxo is not None:
            return
        if not self.voz or not self.gravacao:
            self.avisar("Falta adicionar uma voz." if not self.voz else "Falta gravar a sua interpretação.",
                        erro=True)
            return
        self.parar_som()
        gravacao, voz = self.gravacao, self.voz
        ajustes = dict(passos=self.passos.get(), segundos=self.segundos.get(), forca=self.forca.get(),
                       clareza=self.clareza.get(), variacao=self.variacao)
        self.ocupado, self.inicio, self.resultado = True, time.time(), None
        self.audios.pop("clone", None)
        self.titulo_clone.configure(text=f"Na voz de {voz}")
        self.botao_converter.configure(state="disabled", text="Convertendo")
        for b in (self.ouvir_clone, self.botao_salvar):
            b.configure(state="disabled")
        self.onda_clone.mostrar(self.onda_sua.picos, 0)
        self.avisar("Preparando. Na primeira vez o app baixa os modelos, uns 2,5 GB.")

        def trabalho():
            try:
                saida = motor.converter(gravacao, voz, progresso=lambda i, n: self.fila.put(("passo", i, n)),
                                        **ajustes)
                self.fila.put(("fim", *saida))
            except Exception as e:
                traceback.print_exc()
                self.fila.put(("erro", str(e)))

        threading.Thread(target=trabalho, daemon=True).start()

    def receber(self, tipo, *dados):
        if tipo == "passo":
            self.onda_clone.andar(dados[0] / dados[1])
            self.avisar(f"Convertendo: passo {dados[0]} de {dados[1]}")
            return
        self.ocupado = False
        self.botao_converter.configure(state="normal", text="Converter")
        if tipo == "erro":
            self.onda_clone.mostrar()
            self.relogio_clone.configure(text="")
            self.avisar(f"A conversão falhou: {dados[0]}", erro=True)
            return
        self.resultado, resumo = dados
        self.carregar("clone", self.resultado)
        for b in (self.ouvir_clone, self.botao_salvar):
            b.configure(state="normal")
        self.avisar(resumo)
        if self.fluxo is None:
            self.tocar("clone")

    def salvar(self):
        if not self.resultado:
            return
        destino = filedialog.asksaveasfilename(defaultextension=".wav", initialfile=f"{self.voz}.wav")
        if destino:
            shutil.copy(self.resultado, destino)
            self.avisar(f"Salvo em {destino}")

    # ---------- atualização da tela ----------
    def avisar(self, texto, erro=False):
        self.status.configure(text=texto, text_color=SUA if erro else SUAVE)

    def pulso(self):
        while not self.fila.empty():
            self.receber(*self.fila.get())
        if self.fluxo is not None and self.blocos:
            niveis = np.array([np.sqrt(np.mean(b ** 2)) for b in self.blocos[-400:]])
            self.onda_sua.mostrar(np.clip(niveis * 6, 0, 1))
            self.relogio_sua.configure(text=tempo(sum(map(len, self.blocos)) / TAXA))
        if self.ocupado:
            self.relogio_clone.configure(text=tempo(time.time() - self.inicio))
        if self.tocando:
            qual, inicio, dura = self.tocando
            passou = time.time() - inicio
            if passou >= dura:
                self.parar_som()
            else:
                self.lado(qual)[0].andar(passou / dura)
                self.lado(qual)[1].configure(text=f"{tempo(passou)} / {tempo(dura)}")
        self.after(60, self.pulso)


def abrir_janela():
    ctk.set_appearance_mode("dark")
    raiz = ctk.CTk()
    return raiz, App(raiz)


if __name__ == "__main__":
    abrir_janela()[0].mainloop()
