"""Motor de conversão (Seed-VC V2). Deve rodar com a pasta do seed-vc como pasta atual."""
import contextlib
import functools
import os
import platform
import sys
import tempfile
import time
from pathlib import Path

import librosa
import numpy as np
import soundfile as sf
import torch
import torchaudio

sys.path.insert(0, os.getcwd())

DADOS = Path(os.environ.get("MEUCLONADOR_DADOS", Path.home() / "Library/Application Support/MeuClonador"))
VOZES = DADOS / "minhas_vozes"
SAIDAS = DADOS / "minhas_saidas"
AUDIO = {".wav", ".mp3", ".m4a", ".flac", ".ogg", ".aac", ".aiff", ".aif", ".mp4", ".webm"}

# Antes do macOS 14 a placa gráfica não faz FFT: tudo no processador, menos a
# difusão (a parte pesada, sem FFT), que tenta usar a placa.
_mac = platform.mac_ver()[0]
_tem_mps = torch.backends.mps.is_available()
_antigo = bool(_mac) and int(_mac.split(".")[0]) < 14
DEVICE = torch.device("mps" if _tem_mps and not _antigo else "cpu")
GPU = torch.device("mps") if _tem_mps and _antigo else None
if DEVICE.type == "mps":
    torch.autocast = lambda *a, **k: contextlib.nullcontext()

MARCA = DADOS / "teste_da_placa_em_andamento"
estado = {"gpu": None, "estilo": None, "progresso": None}


def listar_vozes():
    VOZES.mkdir(parents=True, exist_ok=True)
    return sorted(p.name for p in VOZES.iterdir() if p.is_dir())


def salvar_voz(arquivos, nome):
    import shutil
    ruins = [Path(a).name for a in arquivos if Path(a).suffix.lower() not in AUDIO]
    if ruins:
        raise ValueError("Não é áudio: " + ", ".join(ruins))
    nome = "".join(c for c in nome if c.isalnum() or c in " -_").strip() or "voz"
    pasta = VOZES / nome
    pasta.mkdir(parents=True, exist_ok=True)
    n = len(list(pasta.iterdir()))
    for i, a in enumerate(arquivos, n + 1):
        shutil.copy(a, pasta / f"{i:03d}{Path(a).suffix.lower()}")
    return nome


def _testar_gpu(modelo, entrada):
    """Faz um passo no processador e na placa; só usa a placa se bater e for mais rápida."""
    if MARCA.exists():
        return False  # a placa derrubou o app da última vez
    MARCA.touch()
    try:
        t = time.time()
        certo = modelo.estimator(*entrada)
        t_cpu = time.time() - t
        modelo.to(GPU)
        na_gpu = [e.to(GPU) for e in entrada]
        modelo.estimator(*na_gpu).cpu()  # aquecimento
        t = time.time()
        obtido = modelo.estimator(*na_gpu).cpu()
        t_gpu = time.time() - t
        ok = float((obtido - certo).norm() / certo.norm()) < 0.02 and t_gpu < t_cpu
        print(f"Teste da placa: {t_gpu:.2f}s contra {t_cpu:.2f}s -> {'placa' if ok else 'processador'}")
    except Exception as e:
        ok = False
        print(f"A placa gráfica não serviu ({e}).")
    if not ok:
        modelo.to("cpu")
    MARCA.unlink(missing_ok=True)
    return ok


def _passos_com_progresso(intervalo):
    total = len(intervalo)
    for i, passo in enumerate(intervalo, 1):
        yield passo
        if estado["progresso"]:
            estado["progresso"](i, total)


@functools.lru_cache(maxsize=1)
def _modelo():
    import yaml
    from hydra.utils import instantiate
    from omegaconf import DictConfig
    import modules.v2.cfm as cfm

    with open("configs/v2/vc_wrapper.yaml") as f:
        vc = instantiate(DictConfig(yaml.safe_load(f)))
    vc.load_checkpoints()
    # Partes que só servem para converter estilo e sotaque: libera a memória.
    vc.ar = vc.ar_length_regulator = vc.content_extractor_narrow = None
    vc.to(DEVICE)
    vc.eval()
    estilo_original = vc.compute_style
    vc.compute_style = lambda w, *a: estilo_original(w, *a) if estado["estilo"] is None else estado["estilo"]
    cfm.tqdm = _passos_com_progresso
    original = cfm.CFM.solve_euler

    @torch.inference_mode()
    def difusao(self, x, x_lens, prompt, mu, style, t_span, cfg=(0.7, 0.7), random_voice=False):
        origem = x.device
        if GPU and estado["gpu"] is None:
            px = torch.zeros_like(x)
            px[..., :prompt.size(-1)] = prompt
            nada, sem_estilo = torch.zeros_like(px), torch.zeros_like(style)
            estado["gpu"] = _testar_gpu(self, [
                torch.cat([x, x, x]), torch.cat([px, nada, nada]), torch.cat([x_lens] * 3),
                torch.full((3,), float(t_span[0]), device=origem),
                torch.cat([style, sem_estilo, sem_estilo]), torch.cat([mu, mu, torch.zeros_like(mu)])])
        if GPU and estado["gpu"]:
            x, x_lens, prompt, mu, style, t_span = (v.to(GPU) for v in (x, x_lens, prompt, mu, style, t_span))
        return original(self, x, x_lens, prompt, mu, style, t_span, cfg, random_voice).to(origem)

    cfm.CFM.solve_euler = difusao
    return vc


def _falas(caminho):
    """Trechos com fala (sem silêncio), com volume parecido entre arquivos."""
    y, _ = librosa.load(str(caminho), sr=44100, duration=90)
    falas = [y[a:b] for a, b in librosa.effects.split(y, top_db=35) if b - a > 44100 * 0.4]
    if not falas:
        return []
    volume = np.sqrt(np.mean(np.concatenate(falas) ** 2)) + 1e-9
    return [np.clip(f * (0.08 / volume), -0.99, 0.99) for f in falas]


@torch.no_grad()
def _identidade(vc, falas):
    onda = torch.from_numpy(np.concatenate(falas)).float()[None]
    onda = torchaudio.functional.resample(onda, 44100, 16000)
    feat = torchaudio.compliance.kaldi.fbank(onda, num_mel_bins=80, dither=0, sample_frequency=16000)
    feat = feat - feat.mean(dim=0, keepdim=True)
    return vc.style_encoder(feat[None].to(DEVICE))


def _preparar_voz(vc, voz, segundos):
    """Monta a amostra com trechos de todos os arquivos e a identidade média deles."""
    arquivos = sorted(f for f in (VOZES / voz).iterdir() if f.suffix.lower() in AUDIO)
    por_arquivo = [f for f in (_falas(a) for a in arquivos) if f]
    if not por_arquivo:
        raise ValueError("Não encontrei fala nos arquivos dessa voz.")
    vetores = torch.cat([_identidade(vc, f) for f in por_arquivo])
    media = vetores.mean(0, keepdim=True)
    estilo = media * (vetores.norm(dim=1).mean() / media.norm())
    falta, pedacos, pausa = int(segundos * 44100), [], np.zeros(int(0.15 * 44100), np.float32)
    filas = [list(f) for f in por_arquivo]
    while falta > 44100 * 0.4 and any(filas):
        for fila in filas:
            if fila and falta > 44100 * 0.4:
                trecho = fila.pop(0)[:falta]
                pedacos += [trecho, pausa]
                falta -= len(trecho) + len(pausa)
    destino = Path(tempfile.mkdtemp()) / "voz.wav"
    sf.write(destino, np.concatenate(pedacos), 44100)
    return destino, estilo


def converter(gravacao, voz, passos=25, segundos=20, forca=0.7, clareza=1.3, variacao=1, progresso=None):
    """Devolve (caminho do áudio, resumo)."""
    inicio = time.time()
    estado["progresso"] = progresso
    vc = _modelo()
    amostra, estado["estilo"] = _preparar_voz(vc, voz, segundos)
    torch.manual_seed(int(variacao))
    audio = None
    for _, completo in vc.convert_voice_with_streaming(
            str(gravacao), str(amostra), diffusion_steps=int(passos), similarity_cfg_rate=float(forca),
            intelligebility_cfg_rate=float(clareza), convert_style=False, device=DEVICE, dtype=torch.float32):
        audio = completo if completo is not None else audio
    taxa, onda = audio
    SAIDAS.mkdir(parents=True, exist_ok=True)
    destino = SAIDAS / f"{time.strftime('%Y%m%d-%H%M%S')}-v{int(variacao)}.wav"
    sf.write(destino, onda, taxa)
    onde = "placa gráfica" if estado["gpu"] or DEVICE.type != "cpu" else "processador"
    return str(destino), (f"{time.time() - inicio:.0f} s para {len(onda) / taxa:.1f} s de áudio | {onde} | "
                          f"variação {int(variacao)}")
