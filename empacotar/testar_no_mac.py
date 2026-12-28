"""Teste no GitHub Actions: cria uma voz com o `say` do macOS, converte e abre a janela."""
import subprocess
import tkinter as tk

import soundfile as sf

import janela
import motor

for nome, texto in (("voz", "Bom dia, hoje o tempo está ótimo para passear no parque."),
                    ("fala", "Três carros passaram pela porta.")):
    subprocess.run(["say", "-o", f"/tmp/{nome}.aiff", texto], check=True)
    y, sr = sf.read(f"/tmp/{nome}.aiff")
    sf.write(f"/tmp/{nome}.wav", y, sr)
motor.salvar_voz(["/tmp/voz.wav"], "teste")
passos = []
saida, resumo = motor.converter("/tmp/fala.wav", "teste", passos=8, segundos=5,
                                progresso=lambda i, n: passos.append(i))
print(resumo)
assert sf.info(saida).duration > 1 and passos
raiz = tk.Tk()
janela.App(raiz)
raiz.update()
print("Janela OK")
raiz.destroy()
