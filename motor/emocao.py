"""Devolve ao clone a entonação da gravação e aplica o clima escolhido.

O motor troca o timbre, mas perde parte da melodia da fala. Clone e gravação têm o
mesmo tempo, então dá para copiar a curva de tom de uma para o outro (PSOLA).
"""
import numpy as np
import parselmouth
from parselmouth.praat import call

# amplitude da melodia, deslocamento em semitons, duração
CLIMAS = {
    "natural": (1.00, 0.0, 1.00),
    "alegre": (1.25, 1.0, 0.96),
    "animado": (1.45, 1.6, 0.91),
    "suspense": (0.70, -1.6, 1.14),
    "drama": (1.35, -0.6, 1.08),
    "triste": (0.62, -1.2, 1.13),
    "bravo": (1.20, -0.4, 0.93),
}
PASSO = 0.01


def _curva(som, tempos):
    """Tom em semitons nos instantes pedidos; NaN onde não há voz."""
    tom = som.to_pitch_ac(time_step=PASSO, pitch_floor=65, pitch_ceiling=600)
    hz = np.array([tom.get_value_at_time(t) for t in tempos])
    st = 12 * np.log2(hz)
    ok = ~np.isnan(st)
    if ok.sum() > 5:  # descarta saltos de oitava do detector
        st[ok & (np.abs(st - np.nanmedian(st)) > 13)] = np.nan
    return st


def _continua(st, tempos):
    """Preenche os trechos sem voz e suaviza de leve."""
    ok = ~np.isnan(st)
    cheia = np.interp(tempos, tempos[ok], st[ok])
    janela = np.hanning(7)
    return np.convolve(np.pad(cheia, 3, mode="edge"), janela / janela.sum(), mode="valid")


def _faixa(st):
    """Quanto a voz sobe e desce, em semitons (sem os extremos)."""
    return float(np.nanpercentile(st, 90) - np.nanpercentile(st, 10))


def faixa_da_voz(sons):
    """Faixa típica da voz de destino, medida nas amostras dela."""
    faixas = []
    for som in sons:
        st = _curva(som, np.arange(PASSO, som.duration, PASSO))
        if (~np.isnan(st)).sum() > 100:
            faixas.append(_faixa(st))
    return float(np.median(faixas)) if faixas else None


def aplicar(bruto, gravacao, destino, clima="natural", intensidade=0.6, melodia=0.3, faixa=None):
    clone, fonte = parselmouth.Sound(str(bruto)), gravacao
    if clone.n_channels > 1:
        clone = clone.convert_to_mono()
    amplitude, desloca, duracao = CLIMAS[clima]
    amplitude = 1 + (amplitude - 1) * intensidade
    desloca *= intensidade
    duracao = 1 + (duracao - 1) * intensidade
    tempos = np.arange(PASSO, clone.duration, PASSO)
    c = _curva(clone, tempos)
    # mesma fala, mesmo tempo: corrige só a pequena diferença de arredondamento
    f = _curva(fonte, tempos * fonte.duration / clone.duration)
    com_voz = ~np.isnan(c)
    if com_voz.sum() < 5 or (melodia == 0 and clima == "natural"):
        clone.save(str(destino), "WAV")
        return
    centro = np.nanmedian(c)
    curva = _continua(c, tempos) - centro
    if (~np.isnan(f)).sum() >= 5:
        sua = _continua(f, tempos) - np.nanmedian(f)
        if faixa:  # a sua melodia, na faixa em que essa voz costuma falar
            sua *= np.clip(faixa / max(_faixa(f), 0.5), 0.6, 1.5)
        curva = (1 - melodia) * curva + melodia * sua
    nova = centro + np.clip(curva * amplitude, -11, 11) + desloca
    manip = call(clone, "To Manipulation", PASSO, 65, 600)
    trilha = call("Create PitchTier", "tom", 0, clone.duration)
    for t, s in zip(tempos[com_voz], nova[com_voz]):
        call(trilha, "Add point", float(t), float(2 ** (s / 12)))
    call([manip, trilha], "Replace pitch tier")
    if abs(duracao - 1) > 0.005:
        ritmo = call("Create DurationTier", "ritmo", 0, clone.duration)
        call(ritmo, "Add point", 0.0, float(duracao))
        call([manip, ritmo], "Replace duration tier")
    saida = call(manip, "Get resynthesis (overlap-add)")
    antes, depois = clone.get_rms(), saida.get_rms()
    v = saida.values * (antes / max(depois, 1e-9))
    pico = np.abs(v).max()
    parselmouth.Sound(v / max(1.0, pico / 0.98), saida.sampling_frequency).save(str(destino), "WAV")
