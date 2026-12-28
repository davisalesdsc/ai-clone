"""Motor de conversão: a parte de voz para voz do Chatterbox (Resemble AI)."""
import functools
import importlib.util
import math
import os
import sys
import tempfile
import time
import types
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf
import torch

DADOS = Path(os.environ.get("MEUCLONADOR_DADOS", Path.home() / "Library/Application Support/MeuClonador"))
VOZES = DADOS / "minhas_vozes"
SAIDAS = DADOS / "minhas_saidas"
AUDIO = {".wav", ".mp3", ".m4a", ".flac", ".ogg", ".aac", ".aiff", ".aif", ".mp4", ".webm"}
REPO, REVISAO = "ResembleAI/Chatterbox-Multilingual-pt-br", "b3952f18bc2eaa72b9bd7c17d2c4653bcad4770d"

# Antes do macOS 14 a placa gráfica não faz FFT: tudo no processador, menos a
# difusão (a parte pesada, sem FFT), que tenta usar a placa.
GPU = torch.device("mps") if torch.backends.mps.is_available() else None
TAXA = 24000
AMOSTRA = 10  # o modelo aproveita até 10 segundos de amostra
BLOCO = 20  # segundos convertidos por vez

MARCA = DADOS / "teste_da_placa_em_andamento"
estado = {"gpu": None, "progresso": None, "feitos": 0, "total": 1}


def _testar_gpu(rede, calcular, entrada):
    """Faz um passo no processador e na placa; só usa a placa se bater e for mais rápida."""
    if MARCA.exists():
        return False  # a placa derrubou o app da última vez
    MARCA.touch()
    try:
        t = time.time()
        certo = calcular(**entrada)
        t_cpu = time.time() - t
        rede.to(GPU)
        na_gpu = _para(entrada, GPU)
        calcular(**na_gpu).cpu()  # aquecimento
        t = time.time()
        obtido = calcular(**na_gpu).cpu()
        t_gpu = time.time() - t
        ok = float((obtido - certo).norm() / certo.norm()) < 0.02 and t_gpu < t_cpu
        print(f"Teste da placa: {t_gpu:.2f}s contra {t_cpu:.2f}s -> {'placa' if ok else 'processador'}")
    except Exception as e:
        ok = False
        print(f"A placa gráfica não serviu ({e}).")
    if not ok:
        rede.to("cpu")
    MARCA.unlink(missing_ok=True)
    return ok


def _para(entrada, onde):
    return {k: v.to(onde) if torch.is_tensor(v) else v for k, v in entrada.items()}


@functools.lru_cache(maxsize=1)
def _modelo():
    # O pacote inteiro puxa a parte de ler texto; aqui só entra a de voz para voz.
    pacote = types.ModuleType("chatterbox")
    pacote.__path__ = list(importlib.util.find_spec("chatterbox").submodule_search_locations)
    sys.modules["chatterbox"] = pacote
    from chatterbox.models.s3gen import S3Gen
    from huggingface_hub import hf_hub_download
    from safetensors.torch import load_file

    modelo = S3Gen()
    modelo.load_state_dict(load_file(hf_hub_download(REPO, "s3gen_v3.safetensors", revision=REVISAO)), strict=False)
    modelo.eval()
    rede = modelo.flow.decoder.estimator
    calcular = rede.forward

    def passo(**entrada):
        if GPU and estado["gpu"] is None:
            estado["gpu"] = _testar_gpu(rede, calcular, entrada)
        saida = calcular(**_para(entrada, GPU)).cpu() if estado["gpu"] else calcular(**entrada)
        estado["feitos"] += 1
        if estado["progresso"]:
            estado["progresso"](min(estado["feitos"], estado["total"]), estado["total"])
        return saida

    rede.forward = passo
    return modelo


@functools.lru_cache(maxsize=1)
def _marca():
    import perth
    return perth.PerthImplicitWatermarker()


def _falas(caminho):
    """Trechos com fala (sem silêncio), com volume parecido entre arquivos."""
    y, _ = librosa.load(str(caminho), sr=TAXA, duration=90)
    falas = [y[a:b] for a, b in librosa.effects.split(y, top_db=35) if b - a > TAXA * 0.4]
    if not falas:
        return []
    volume = np.sqrt(np.mean(np.concatenate(falas) ** 2)) + 1e-9
    return [np.clip(f * (0.08 / volume), -0.99, 0.99) for f in falas]


def _identidade(modelo, falas):
    onda = librosa.resample(np.concatenate(falas), orig_sr=TAXA, target_sr=16000)
    return modelo.speaker_encoder.inference(torch.from_numpy(onda).float()[None])


def _preparar_voz(modelo, voz):
    """Amostra com trechos de todos os arquivos e a identidade média de tudo que foi enviado."""
    arquivos = sorted(f for f in (VOZES / voz).iterdir() if f.suffix.lower() in AUDIO)
    por_arquivo = [f for f in (_falas(a) for a in arquivos) if f]
    if not por_arquivo:
        raise ValueError("Não encontrei fala nos arquivos dessa voz.")
    vetores = torch.cat([_identidade(modelo, f) for f in por_arquivo])
    media = vetores.mean(0, keepdim=True)
    falta, pedacos, pausa = AMOSTRA * TAXA, [], np.zeros(int(0.15 * TAXA), np.float32)
    filas = [list(f) for f in por_arquivo]
    while falta > TAXA * 0.4 and any(filas):
        for fila in filas:
            if fila and falta > TAXA * 0.4:
                trecho = fila.pop(0)[:falta]
                pedacos += [trecho, pausa]
                falta -= len(trecho) + len(pausa)
    amostra = np.concatenate(pedacos)[:AMOSTRA * TAXA].astype(np.float32)
    ref = modelo.embed_ref(amostra, TAXA, device="cpu")
    ref["embedding"] = media * (vetores.norm(dim=1).mean() / media.norm())
    return ref


def _blocos(y):
    """Corta o áudio longo nos pontos mais silenciosos."""
    cortes, maximo = [0], BLOCO * 16000
    while len(y) - cortes[-1] > maximo:
        de = cortes[-1] + maximo // 2
        volume = librosa.feature.rms(y=y[de:cortes[-1] + maximo], frame_length=1600, hop_length=320)[0]
        cortes.append(de + int(volume.argmin()) * 320)
    cortes.append(len(y))
    return [y[a:b] for a, b in zip(cortes, cortes[1:])]


def _som(caminho, limite=None):
    import parselmouth
    y, sr = librosa.load(str(caminho), sr=None, mono=True, duration=limite)
    return parselmouth.Sound(y.astype(np.float64), sr)


@functools.lru_cache(maxsize=32)
def _faixa(arquivos):
    import emocao
    return emocao.faixa_da_voz([_som(a, 60) for a, _ in arquivos])


@torch.inference_mode()
def colorir(bruto, gravacao, arquivo, voz, **cor):
    """Aplica a entonação da gravação e o clima escolhido. Leva uma fração de segundo."""
    import emocao
    amostras = tuple((str(f), f.stat().st_mtime) for f in sorted((VOZES / voz).iterdir())
                     if f.suffix.lower() in AUDIO)
    emocao.aplicar(bruto, _som(gravacao), arquivo, faixa=_faixa(amostras), **cor)
    y, taxa = sf.read(str(arquivo), dtype="float32")
    # Marca inaudível de áudio gerado por IA, a mesma que o Chatterbox põe.
    sf.write(str(arquivo), np.clip(_marca().apply_watermark(y, sample_rate=taxa), -0.99, 0.99), taxa)
    return {"arquivo": str(arquivo)}


@torch.inference_mode()
def converter(gravacao, voz, passos=15, forca=0.7, variacao=1, progresso=None, **cor):
    """Devolve o caminho do áudio, quantos segundos levou e onde calculou."""
    inicio = time.time()
    modelo = _modelo()
    ref = _preparar_voz(modelo, voz)
    y, _ = librosa.load(str(gravacao), sr=16000)
    if len(y) < 16000 * 0.5:
        raise ValueError("A gravação está curta demais.")
    blocos = _blocos(y)
    estado.update(progresso=progresso, feitos=0, total=int(passos) * len(blocos))
    modelo.flow.decoder.inference_cfg_rate = float(forca)
    torch.manual_seed(int(variacao))
    partes = []
    for bloco in blocos:
        fichas, _ = modelo.tokenizer(torch.from_numpy(bloco)[None])
        onda, _ = modelo.inference(speech_tokens=fichas, ref_dict=ref, n_cfm_timesteps=int(passos))
        onda, tamanho = onda.squeeze().numpy(), math.ceil(len(bloco) * TAXA / 16000)
        partes.append(np.pad(onda[:tamanho], (0, max(0, tamanho - len(onda)))))
    SAIDAS.mkdir(parents=True, exist_ok=True)
    destino = SAIDAS / f"{time.strftime('%Y%m%d-%H%M%S')}-v{int(variacao)}.wav"
    bruto = Path(tempfile.mkdtemp()) / "bruto.wav"  # sem emoção, para poder trocar depois
    sf.write(bruto, np.concatenate(partes), TAXA)
    colorir(bruto, gravacao, destino, voz, **cor)
    return {"arquivo": str(destino), "bruto": str(bruto), "levou": time.time() - inicio,
            "onde": "placa gráfica" if estado["gpu"] else "processador"}
