"""Teste no GitHub Actions: cria uma voz com o `say` do macOS, converte e abre a janela."""
import subprocess
import time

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
raiz, tela = janela.abrir_janela()
tela.usar_gravacao("/tmp/fala.wav")
tela.carregar("clone", saida)
tela.alternar_ajustes()
raiz.attributes("-topmost", True)
for _ in range(100):
    raiz.update()
    time.sleep(0.02)
print("Janela OK")
subprocess.run(["screencapture", "-x", "/tmp/janela.png"])
raiz.destroy()
