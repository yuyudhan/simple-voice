#!/usr/bin/env python3
# FilePath: scripts/models/indic-flex/indic_kv.py
"""Indic-Transcribe-Flex decoder with a KV cache -> one stateful Core ML model (MLState) for the Neural Engine.

The published DecoderInt4 has no memory between tokens: every step re-runs all 256 positions through 24 layers,
so Simple Voice ran it on the GPU. DecoderKV keeps the attention keys and values in Core ML states instead, two
fp16 states per layer (48; 96 per-layer states, or one stacked state updated by slices, fail the Neural Engine
compile with error -14):
  self{i}   [1, 2, 256, 1024]  self-attention keys (pre-scaled) and values, one row per position
  cross{i}  [1, 2, 188, 1024]  cross-attention keys (pre-scaled) and values of the encoder frames
and three functions sharing them (one multifunction package):
  fill    encoder [1, 1024, 188] (EncoderInt4's output) -> writes every cross{i} and zeroes every self{i}
  prompt  prompt_ids [1, 10], additive encoder mask [1, 1, 1, 188] -> logits [1, 1, 7152] after the last prompt
          token; writes positions 0-9
  step    input_id [1, 1], position one-hot [1, 256, 1], additive self mask [1, 1, 1, 256], additive encoder mask
          [1, 1, 1, 188] -> logits [1, 1, 7152]; writes the token's key and value at its position
prompt and step run the decoder and the head (the published Projection, fused, kept fp16).

The weights are DecoderInt4's own (each int4 block times its scale, read from the published package, the int4
position table included), so DecoderKV computes with what today's decoder computes with. The Neural Engine does
not run int4 per-block weights (Core ML puts those linears on the CPU), so they are re-compressed with `--weights`:
pal4 (4-bit k-means palettes per 16 output channels) is what is published: every op but the token lookup and the
mask arithmetic around it runs on the Neural Engine, the tokens equal the published decoder's on every clip, and it
is 214 MB.

Commands (each reads and writes WORK; NeMo steps need WORK/nemo and WORK/flex from indic_flex.py):
  parity    NeMo: KV-cache greedy in PyTorch == indic_flex's full-sequence greedy, token for token, on every clip
  trace     NeMo + --published: trace fill, prompt and step over DecoderInt4's weights
            -> WORK/kv/{Fill,Prompt,Step}.pt
  coreml    traced parts -> fp16 packages (kept as *16.mlpackage) -> --weights -> DecoderKV.mlpackage
            (multifunction) -> WORK/kv/DecoderKV.mlmodelc
  plan      Core ML compute plan of every function (needs coreml --keep): ops off the Neural Engine
  validate  Core ML: published Preprocessor + EncoderInt4 (GPU) + DecoderKV vs published DecoderInt4 + Projection,
            the token ids must be identical on every clip; prints latencies
"""
from __future__ import annotations

import argparse
import logging
import os
import sys
import time

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import indic_flex as fx  # noqa: E402 - sibling script

log = logging.getLogger("indic_kv")

S = fx.DEC_STEPS  # decoder positions, as in DecoderInt4
T = fx.ENC_FRAMES
D = fx.D
V = fx.VOCAB_SIZE
NEG = -10000.0  # NeMo's NEG_INF for attention masks
PACKAGE = "DecoderKV"
PARTS = ("Fill", "Prompt", "Step")  # traced parts; Core ML functions fill, prompt, step
PROMPT_TOKENS = 10  # the canary2 prompt length


def kv_dir(work):
    path = os.path.join(work, "kv")
    os.makedirs(path, exist_ok=True)
    return path


# ---------------------------------------------------------------- PyTorch modules over NeMo's weights
def build_modules(m, cache_dtype):
    """(fill, prompt, step) torch modules over NeMo's transf_decoder and head; the states are buffers of
    `cache_dtype`, shared by the three."""
    import torch
    from torch import nn

    nm = m.transf_decoder
    dec, emb = nm._decoder, nm._embedding
    layers = dec.layers
    heads = layers[0].first_sub_layer.num_attention_heads
    head_size = D // heads
    scale = layers[0].first_sub_layer.attn_scale
    n_layers = len(layers)
    if emb.learn_positional_encodings or getattr(emb, "token_type_embedding", None) is not None:
        fx.die("Flex's decoder embedding changed: expected fixed positions and no token types")
    if dec.final_layer_norm is None or not all(layer.pre_ln for layer in layers):
        fx.die("Flex's decoder changed: expected pre-LN blocks and a final layer norm")

    # Two states per layer, keys and values stacked: self{i} [1, 2, 256, 1024] and cross{i} [1, 2, 188, 1024].
    # A stacked [24, ...] state updated by slices, or four states per layer (96), does not compile for the
    # Neural Engine (Core ML error -14); 48 states do. One set of tensors serves both modules, as the two
    # Core ML functions share one MLState.
    shared = {name: torch.zeros(1, 2, n, D, dtype=cache_dtype) for name, n in state_shapes(n_layers)}

    def states(module):
        for name, tensor in shared.items():
            module.register_buffer(name, tensor)

    def split(x):  # [1, n, D] -> [1, H, n, d]
        return x.view(1, -1, heads, head_size).permute(0, 2, 1, 3)

    def merge(x):  # [1, H, n, d] -> [1, n, D]
        return x.permute(0, 2, 1, 3).reshape(1, -1, D)

    def attend(q, k, v, mask):  # q [1, 1, D] scaled, k / v [1, n, D] (k scaled), mask [1, 1, 1, n] additive
        scores = torch.matmul(split(q), split(k.to(q.dtype)).transpose(-1, -2)) + mask
        return merge(torch.matmul(torch.softmax(scores, dim=-1), split(v.to(q.dtype))))

    class Fill(nn.Module):
        def __init__(self):
            super().__init__()
            self.layers = layers
            states(self)

        def forward(self, encoder):
            e = encoder.transpose(1, 2)  # [1, T, D]
            for i, layer in enumerate(self.layers):
                ca = layer.second_sub_layer
                getattr(self, f"cross{i}")[:] = torch.stack([ca.key_net(e) / scale, ca.value_net(e)], dim=1)
                getattr(self, f"self{i}")[:] = torch.zeros(1, 2, S, D)
            return e[:, :1, :8]

    class Head(nn.Module):
        """Token and position embedding in, logits out: the parts `prompt` and `step` share."""

        def __init__(self):
            super().__init__()
            self.token = emb.token_embedding
            # The fixed sine table, shaped like the constant DecoderInt4 quantized ([1, 256, 1024]).
            self.position = nn.Parameter(emb.position_embedding.pos_enc[:S].clone().unsqueeze(0), requires_grad=False)
            self.embedding_norm = emb.layer_norm
            self.layers = layers
            self.final_norm = dec.final_layer_norm
            # Flex ties the head to the token embedding. DecoderInt4 quantized the embedding and the
            # published Projection kept the head fp16, so the head gets its own copy of the weight.
            head = m.log_softmax.mlp.layer0
            self.head = nn.Linear(D, V)
            self.head.weight = nn.Parameter(head.weight.detach().clone(), requires_grad=False)
            self.head.bias = nn.Parameter(head.bias.detach().clone(), requires_grad=False)
            states(self)

        def block(self, i, layer, x, k, v, self_mask, cross_mask):
            """Layer `i` for queries `x` given its self-attention keys / values (cache included)."""
            sa, ca = layer.first_sub_layer, layer.second_sub_layer
            x = x + sa.out_projection(attend(sa.query_net(layer.layer_norm_1(x)) / scale, k, v, self_mask))
            h = layer.layer_norm_2(x)
            cross = getattr(self, f"cross{i}")
            x = x + ca.out_projection(attend(ca.query_net(h) / scale, cross[:, 0], cross[:, 1], cross_mask))
            return x + layer.third_sub_layer(layer.layer_norm_3(x))

    class Prompt(Head):
        """The whole prompt (positions 0..P-1) in one call, right after `fill`."""

        def forward(self, prompt_ids, cross_mask):
            n = prompt_ids.shape[1]
            x = self.embedding_norm(self.token(prompt_ids) + self.position[:, :n])
            causal = torch.triu(torch.full((n, n), NEG), diagonal=1).view(1, 1, n, n)
            for i, layer in enumerate(self.layers):
                sa = layer.first_sub_layer
                h = layer.layer_norm_1(x)
                k, v = sa.key_net(h) / scale, sa.value_net(h)
                cache = getattr(self, f"self{i}")
                cache[:, :, :n] = torch.stack([k, v], dim=1)
                x = self.block(i, layer, x, k, v, causal, cross_mask)
            return self.head(self.final_norm(x[:, -1:]))

    class Step(Head):
        """One token at `position` (one-hot), attending to every earlier position."""

        def forward(self, input_id, position, self_mask, cross_mask):
            keep = 1.0 - position
            x = self.embedding_norm(self.token(input_id) + (self.position * position).sum(dim=1, keepdim=True))
            for i, layer in enumerate(self.layers):
                sa = layer.first_sub_layer
                cache = getattr(self, f"self{i}")
                h = layer.layer_norm_1(x)
                k = cache[:, 0] * keep + (sa.key_net(h) / scale) * position
                v = cache[:, 1] * keep + sa.value_net(h) * position
                cache[:] = torch.stack([k, v], dim=1)
                x = self.block(i, layer, x, k, v, self_mask, cross_mask)
            return self.head(self.final_norm(x))

    return Fill().eval(), Prompt().eval(), Step().eval()


def step_inputs(token, pos, enc_len, xp=np):
    """The step's four inputs for `token` at decoder position `pos` (numpy, or torch when xp is torch)."""
    onehot = np.zeros((1, S, 1), np.float32)
    onehot[0, pos, 0] = 1.0
    self_mask = np.full((1, 1, 1, S), NEG, np.float32)
    self_mask[..., : pos + 1] = 0.0
    ids = np.array([[token]], np.int32)
    if xp is np:
        return ids, onehot, self_mask, cross_mask(enc_len)
    return (xp.from_numpy(ids).long(), xp.from_numpy(onehot), xp.from_numpy(self_mask),
            xp.from_numpy(cross_mask(enc_len)))


def greedy(prompt, run_prompt, run_step):
    """FluidAudio's loop over the KV cache: the prompt in one call, then each argmax token one step at a time,
    until EOS or position 254 (the full-sequence loop reads at most row 254 of its 256)."""
    out, nxt = [], int(np.argmax(np.asarray(run_prompt(), dtype=np.float32).reshape(-1)))
    pos = len(prompt)
    while nxt != fx.EOS:
        out.append(nxt)
        if pos >= S - 1:
            break
        nxt = int(np.argmax(np.asarray(run_step(nxt, pos), dtype=np.float32).reshape(-1)))
        pos += 1
    return out


def cross_mask(enc_len):
    mask = np.full((1, 1, 1, T), NEG, np.float32)
    mask[..., : min(max(enc_len, 1), T)] = 0.0
    return mask


# ---------------------------------------------------------------- NeMo commands
def cmd_parity(a):
    import torch

    up = fx.jload(os.path.join(a.work, "upstream.json"))
    path = os.path.join(kv_dir(a.work), "parity.json")
    # The full-sequence decode takes 20-80 s a clip; an earlier run's ids are reused.
    earlier = fx.jload(path) if os.path.exists(path) else {}
    with fx.Guarded(a, "kv-parity"):
        m = fx.load_nemo(a.work)
        fill, prompt_step, step = build_modules(m, torch.float32)
        res = {}
        for name, _, _ in fx.clip_list():
            audio = fx.read_clip(os.path.join(fx.HERE, "clips", f"{name}.wav"))
            prompt = fx.clip_prompt(up["prompts"], name)
            _, _, emb, enc_len = fx.torch_encode(m, audio)
            t0 = time.perf_counter()
            full = earlier[name]["full"] if name in earlier else fx.torch_greedy(m, emb, enc_len, prompt)
            t_full = time.perf_counter() - t0 if name not in earlier else earlier[name]["full_s"]
            t0 = time.perf_counter()
            fill(emb.transpose(1, 2))
            n = int(enc_len[0])
            ids = torch.tensor([prompt])
            kv = greedy(prompt, lambda: prompt_step(ids, torch.from_numpy(cross_mask(n)))[0, 0].numpy(),
                        lambda tok, pos: step(*step_inputs(tok, pos, n, torch))[0, 0].numpy())
            t_kv = time.perf_counter() - t0
            res[name] = {"full": full, "kv": kv, "same": full == kv, "full_s": round(t_full, 2), "kv_s": round(t_kv, 2)}
            log.info("parity %s: same=%s full %.2fs kv %.2fs (%d tokens)", name, full == kv, t_full, t_kv, len(kv))
        fx.jdump(res, path)
    if not all(r["same"] for r in res.values()):
        fx.die("KV-cache greedy differs from the full-sequence greedy in PyTorch")


def published_weights(published):
    """The weights DecoderInt4 actually computes with, keyed by NeMo parameter name: each int4 block
    times its fp16 scale, rounded to fp16 as Core ML's constexpr_blockwise_shift_scale does. The position
    table (a [1, 256, 1024] constant there) is under "position"."""
    import re

    from coremltools import libmilstoragepython as milstorage

    folder = os.path.join(published, "DecoderInt4.mlmodelc")
    mil = open(os.path.join(folder, "model.mil"), encoding="utf-8").read()
    blob = milstorage._BlobStorageReader(os.path.join(folder, "weights", "weight.bin"))
    pattern = (r"> (\S+) = constexpr_blockwise_shift_scale\(data = tensor<int4, \[([0-9, ]+)\]>\(BLOBFILE\(path = "
               r"string\(\"@model_path/weights/weight.bin\"\), offset = uint64\((\d+)\)\)\), scale = tensor<fp16, "
               r"\[([0-9, ]+)\]>\((BLOBFILE\(path = string\(\"@model_path/weights/weight.bin\"\), offset = "
               r"uint64\((\d+)\)\)|\[[^()]*\])\)")
    out = {}
    for name, shape, offset, scale_shape, scale_src, scale_offset in re.findall(pattern, mil):
        shape = [int(x) for x in shape.split(",")]
        scale_shape = [int(x) for x in scale_shape.split(",")]
        q = np.asarray(blob.read_int4_data(int(offset)))[: int(np.prod(shape))].reshape(shape).astype(np.float32)
        if scale_offset:
            scale = np.asarray(blob.read_fp16_data(int(scale_offset))).view(np.float16)
        else:  # an inline literal, e.g. [[[0x1.248p-8], ...]]
            scale = np.array([float.fromhex(h) for h in re.findall(r"-?0x[0-9a-fA-F.]+p[-+]?\d+", scale_src)],
                             np.float16)
        scale = scale[: int(np.prod(scale_shape))].reshape(scale_shape).astype(np.float32)
        for axis, (n, s) in enumerate(zip(shape, scale_shape)):
            scale = np.repeat(scale, n // s, axis=axis)
        weight = (q * scale).astype(np.float16)
        if name == "position_embeddings_1_to_fp16_quantized":
            out["position"] = weight
            continue
        m = re.fullmatch(r"d__(.+)_weight_to_fp16_quantized", name)
        if not m:
            fx.die(f"unexpected int4 constant {name} in the published decoder")
        key = m.group(1).replace("embedding_token_embedding", "_embedding.token_embedding")
        key = re.sub(r"^decoder_layers_(\d+)_", r"_decoder.layers.\1.", key)
        key = re.sub(r"_(query_net|key_net|value_net|out_projection|dense_in|dense_out)$", r".\1", key)
        out[key + ".weight"] = weight
    return out


def load_published_weights(m, published):
    """Puts DecoderInt4's dequantized weights into NeMo's decoder, so DecoderKV computes with today's weights."""
    import torch

    weights = published_weights(published)
    params = dict(m.transf_decoder.named_parameters())
    position = weights.pop("position")
    missing = [k for k in weights if k not in params]
    if missing:
        fx.die(f"published weights without a NeMo parameter: {missing[:5]}")
    for key, value in weights.items():
        if tuple(params[key].shape) != value.shape:
            fx.die(f"{key}: published shape {value.shape} != NeMo {tuple(params[key].shape)}")
        params[key].data = torch.from_numpy(value.astype(np.float32))
    log.info("published weights: %d tensors and the position table from DecoderInt4", len(weights))
    return torch.from_numpy(position.astype(np.float32))


def cmd_trace(a):
    import torch

    with fx.Guarded(a, "kv-trace"):
        m = fx.load_nemo(a.work)
        position = load_published_weights(m, a.published)
        fill, prompt, step = build_modules(m, torch.float16)
        prompt.position.data = position
        step.position.data = position
        out = kv_dir(a.work)
        traced = torch.jit.trace(fill, (torch.randn(1, D, T),), check_trace=False, strict=False)
        torch.jit.save(traced, os.path.join(out, "Fill.pt"))
        example = (torch.tensor([fx.jload(os.path.join(a.work, "upstream.json"))["prompts"]["a_hi_romanized"]]),
                   torch.from_numpy(cross_mask(T)))
        if example[0].shape[1] != PROMPT_TOKENS:
            fx.die(f"the prompt has {example[0].shape[1]} tokens, DecoderKV's `prompt` takes {PROMPT_TOKENS}")
        traced = torch.jit.trace(prompt, example, check_trace=False, strict=False)
        torch.jit.save(traced, os.path.join(out, "Prompt.pt"))
        traced = torch.jit.trace(step, step_inputs(4, 13, T, torch), check_trace=False, strict=False)
        torch.jit.save(traced, os.path.join(out, "Step.pt"))
        log.info("trace: Fill.pt, Prompt.pt, Step.pt in %s", out)


# ---------------------------------------------------------------- Core ML
def state_shapes(n_layers):
    """(name, rows) of every state: per layer, self{i} holds the self-attention keys and values (256
    positions), cross{i} the cross-attention ones (188 encoder frames); each is [1, 2, rows, 1024] fp16."""
    return [(f"{kind}{i}", n) for i in range(n_layers) for kind, n in (("self", S), ("cross", T))]


def state_types(n_layers):
    import coremltools as ct

    return [ct.StateType(wrapped_type=ct.TensorType(shape=(1, 2, n, D), dtype=np.float16), name=name)
            for name, n in state_shapes(n_layers)]


WEIGHTS = ("fp16", "int8", "pal4", "pal6", "pal8", "int4block")


def compress(mlmodel, scheme, keep_fp16=()):
    """Weight compression `scheme` (see WEIGHTS); consts named in `keep_fp16` stay fp16.
    int4block is DecoderInt4's (per-block 32), which the Neural Engine does not run."""
    import coremltools.optimize as cto

    if scheme == "fp16":
        return mlmodel
    if scheme == "int4block":
        op = cto.coreml.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int4", granularity="per_block",
                                                block_size=32)
    elif scheme == "int8":
        op = cto.coreml.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")
    else:
        op = cto.coreml.OpPalettizerConfig(mode="kmeans", nbits=int(scheme[3:]), granularity="per_grouped_channel",
                                           group_size=16)
    cfg = cto.coreml.OptimizationConfig(global_config=op, op_name_configs={name: None for name in keep_fp16})
    if scheme.startswith("pal"):
        return cto.coreml.palettize_weights(mlmodel, config=cfg)
    return cto.coreml.linear_quantize_weights(mlmodel, config=cfg)


def head_weight_names(mlmodel):
    """Const names of the head's weight and bias: the only linear producing V outputs."""
    prog = mlmodel._mil_program
    names = []
    for op in prog.functions["main"].operations:
        if op.op_type == "linear" and op.outputs[0].shape[-1] == V:
            if len(op.weight.child_ops) != 1:
                fx.die(f"the head weight {op.weight.op.name} is shared with {[c.name for c in op.weight.child_ops]}")
            names += [op.weight.op.name, op.bias.op.name]
    if len(names) != 2:
        fx.die(f"expected one {V}-way linear head, found consts {names}")
    return names


def cmd_coreml(a):
    """{Fill,Prompt,Step}.pt -> fp16 base packages (kept; *16.mlpackage) -> `--weights` compression ->
    multifunction DecoderKV.mlpackage -> DecoderKV.mlmodelc."""
    import shutil

    import coremltools as ct
    import torch

    out = kv_dir(a.work)
    n_layers = 24
    tt = lambda name, shape, dt: ct.TensorType(name=name, shape=shape, dtype=dt)
    with fx.Guarded(a, "kv-coreml"):
        parts = {}
        for name, inputs, outputs in (
            ("Fill", [tt("encoder", (1, D, T), np.float16)], ["ready"]),
            ("Prompt", [tt("prompt_ids", (1, PROMPT_TOKENS), np.int32), tt("cross_mask", (1, 1, 1, T), np.float16)],
             ["logits"]),
            ("Step", [tt("input_id", (1, 1), np.int32), tt("position", (1, S, 1), np.float16),
                      tt("self_mask", (1, 1, 1, S), np.float16), tt("cross_mask", (1, 1, 1, T), np.float16)],
             ["logits"]),
        ):
            t0 = time.time()
            base = os.path.join(out, f"{name}16.mlpackage")
            kept = os.path.join(out, f"{name}16.fp16.json")  # consts that stay fp16 (a saved model has no MIL)
            if not os.path.isdir(base):
                traced = torch.jit.load(os.path.join(out, f"{name}.pt"), map_location="cpu").eval()
                # Deduplication would fold the head's copy back into the token embedding (see Step).
                pipeline = ct.PassPipeline.DEFAULT
                pipeline.remove_passes(["common::const_deduplication"])
                mlm = ct.convert(traced, inputs=inputs,
                                 outputs=[ct.TensorType(name=o, dtype=np.float16) for o in outputs],
                                 states=state_types(n_layers), compute_precision=ct.precision.FLOAT16,
                                 minimum_deployment_target=ct.target.iOS18, compute_units=ct.ComputeUnit.CPU_AND_NE,
                                 pass_pipeline=pipeline, skip_model_load=True)
                del traced
                fx.jdump(head_weight_names(mlm) if name != "Fill" else [], kept)
                mlm.save(base)
                del mlm
            mlm = ct.models.MLModel(base, skip_model_load=True)
            keep = fx.jload(kept)
            mlm = compress(mlm, a.weights, keep)
            dst = os.path.join(out, f"{name}.mlpackage")
            shutil.rmtree(dst, ignore_errors=True)
            mlm.save(dst)
            parts[name] = dst
            log.info("coreml: %s %s in %.0fs (fp16 kept: %s)", name, a.weights, time.time() - t0, list(keep))
            del mlm
        desc = ct.utils.MultiFunctionDescriptor()
        for name in PARTS:
            desc.add_function(parts[name], src_function_name="main", target_function_name=name.lower())
        desc.default_function_name = "step"
        pkg = os.path.join(out, f"{PACKAGE}.mlpackage")
        shutil.rmtree(pkg, ignore_errors=True)
        ct.utils.save_multifunction(desc, pkg)
        compiled = os.path.join(out, f"{PACKAGE}.mlmodelc")
        shutil.rmtree(compiled, ignore_errors=True)
        ct.utils.compile_model(pkg, compiled)
        if not a.keep:
            for p in parts.values():
                shutil.rmtree(p)
        log.info("coreml: %s (%s)", compiled, a.weights)


def load_kv(work, units):
    """(fill, prompt, step) of DecoderKV.mlmodelc."""
    import coremltools as ct

    path = os.path.join(kv_dir(work), f"{PACKAGE}.mlmodelc")
    return tuple(ct.models.CompiledMLModel(path, units, function_name=p.lower()) for p in PARTS)


def cmd_plan(a):
    """Compute plan of the Fill, Prompt and Step packages (`coreml --keep`): Core ML's compute plan API does
    not read multifunction models."""
    import collections
    import shutil

    import coremltools as ct
    from coremltools.models.compute_device import MLNeuralEngineComputeDevice
    from coremltools.models.compute_plan import MLComputePlan

    report = {}
    for part in PARTS:
        pkg = os.path.join(kv_dir(a.work), f"{part}.mlpackage")
        if not os.path.isdir(pkg):
            fx.die(f"{pkg} is missing: run coreml --keep first")
        compiled = os.path.join(kv_dir(a.work), f"{part}.mlmodelc")
        shutil.rmtree(compiled, ignore_errors=True)
        ct.utils.compile_model(pkg, compiled)
        plan = MLComputePlan.load_from_path(path=compiled, compute_units=ct.ComputeUnit.CPU_AND_NE)
        devices = collections.Counter()
        off_ane = collections.Counter()
        for op in plan.model_structure.program.functions["main"].block.operations:
            usage = plan.get_compute_device_usage_for_mlprogram_operation(op)
            if usage is None:
                continue
            devices[type(usage.preferred_compute_device).__name__] += 1
            if not isinstance(usage.preferred_compute_device, MLNeuralEngineComputeDevice):
                off_ane[op.operator_name] += 1
        report[part] = {"devices": dict(devices), "off_ane_ops": dict(off_ane)}
        log.info("plan %s: %s; off the Neural Engine: %s", part, dict(devices), dict(off_ane))
        shutil.rmtree(compiled)
    fx.jdump(report, os.path.join(kv_dir(a.work), "plan.json"))


class PublishedFront:
    """Published Preprocessor (CPU) + EncoderInt4 (GPU), as the engine loads them (IndicPack.computeUnits)."""

    def __init__(self, models_dir):
        import coremltools as ct

        load = lambda n, cu: ct.models.CompiledMLModel(os.path.join(models_dir, f"{n}.mlmodelc"), cu)
        self.pre = load("Preprocessor", ct.ComputeUnit.CPU_ONLY)
        self.enc = load("EncoderInt4", ct.ComputeUnit.CPU_AND_GPU)

    def encode(self, audio):
        n = min(len(audio), fx.MAX_SAMPLES)
        sig = np.zeros((1, fx.MAX_SAMPLES), np.float32)
        sig[0, :n] = audio[:n]
        p = self.pre.predict({"audio_signal": sig, "audio_length": np.array([n], np.int32)})
        e = self.enc.predict({"features": p["processed"].astype(np.float32),
                              "features_length": p["processed_length"].astype(np.int32).reshape(1)})
        return np.asarray(e["encoder"]), int(np.asarray(e["encoder_length"]).reshape(-1)[0])


def published_ids(dec, proj, encoder, enc_len, prompt):
    """indic_flex.CoreMLCanary's full-sequence loop on an already computed encoder output."""
    emb = np.ascontiguousarray(np.transpose(encoder, (0, 2, 1))).astype(np.float32)
    emask = (np.arange(T) < min(max(enc_len, 1), T)).astype(np.float32)[None, :]
    ids = np.zeros((1, S), np.int32)
    msk = np.zeros((1, S), np.float32)
    ids[0, : len(prompt)] = prompt
    msk[0, : len(prompt)] = 1
    pos, out = len(prompt), []
    while pos < S:
        h = dec.predict({"input_ids": ids, "decoder_mask": msk, "encoder_embeddings": emb, "encoder_mask": emask})
        logits = proj.predict({"hidden": h["decoder"][0, pos - 1][None, :].astype(np.float32)})["logits"]
        nxt = int(np.argmax(logits.reshape(-1)))
        if nxt == fx.EOS:
            break
        out.append(nxt)
        ids[0, pos] = nxt
        msk[0, pos] = 1
        pos += 1
    return out


def kv_ids(fill, prompt_fn, step, encoder, enc_len, prompt):
    state = step.make_state()
    fill.predict({"encoder": encoder.astype(np.float16)}, state=state)
    mask = cross_mask(enc_len).astype(np.float16)

    def run_prompt():
        return prompt_fn.predict({"prompt_ids": np.array([prompt], np.int32), "cross_mask": mask},
                                 state=state)["logits"]

    def run(token, pos):
        ids, onehot, self_mask, _ = step_inputs(token, pos, enc_len)
        return step.predict({"input_id": ids, "position": onehot.astype(np.float16),
                             "self_mask": self_mask.astype(np.float16), "cross_mask": mask}, state=state)["logits"]

    return greedy(prompt, run_prompt, run)


def cmd_validate(a):
    import coremltools as ct

    up = fx.jload(os.path.join(a.work, "upstream.json"))
    pieces = [fx.jload(os.path.join(a.published, "vocab.json"))[str(i)] for i in range(V)]
    units = {"cpu_and_ne": ct.ComputeUnit.CPU_AND_NE, "cpu_and_gpu": ct.ComputeUnit.CPU_AND_GPU,
             "all": ct.ComputeUnit.ALL}
    with fx.Guarded(a, "kv-validate"):
        front = PublishedFront(a.published)
        load = lambda n: ct.models.CompiledMLModel(os.path.join(a.published, f"{n}.mlmodelc"), units[a.old_units])
        old_dec, old_proj = load("DecoderInt4"), load("Projection")
        fill, prompt_fn, step = load_kv(a.work, units[a.new_units])
        res, ok = {}, True
        for name, _, _ in fx.clip_list():
            audio = fx.read_clip(os.path.join(fx.HERE, "clips", f"{name}.wav"))
            prompt = fx.clip_prompt(up["prompts"], name)
            encoder, enc_len = front.encode(audio)
            t0 = time.perf_counter()
            old = published_ids(old_dec, old_proj, encoder, enc_len, prompt)
            t_old = time.perf_counter() - t0
            kv_ids(fill, prompt_fn, step, encoder, enc_len, prompt)  # warm
            t0 = time.perf_counter()
            new = kv_ids(fill, prompt_fn, step, encoder, enc_len, prompt)
            t_new = time.perf_counter() - t0
            same = old == new
            ok &= same
            res[name] = {"same": same, "old_text": fx.detok(pieces, old), "new_text": fx.detok(pieces, new),
                         "old_decode_s": round(t_old, 3), "kv_decode_s": round(t_new, 3), "tokens": len(new)}
            log.info("validate %s: same=%s old %.3fs kv %.3fs | %s", name, same, t_old, t_new, res[name]["new_text"])
            if not same:
                log.info("  old: %s", res[name]["old_text"])
        fx.jdump(res, os.path.join(kv_dir(a.work), "validate.json"))
    if not ok:
        fx.die("DecoderKV's tokens differ from the published decoder's")


COMMANDS = {"parity": cmd_parity, "trace": cmd_trace, "coreml": cmd_coreml, "plan": cmd_plan, "validate": cmd_validate}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("command", choices=list(COMMANDS))
    ap.add_argument("--work", required=True)
    ap.add_argument("--published", help="trace / validate: folder holding the published .mlmodelc files and vocab.json")
    ap.add_argument("--weights", default="pal4", choices=WEIGHTS, help="coreml: weight compression (pal4 is published)")
    ap.add_argument("--old-units", default="cpu_and_gpu", choices=("cpu_and_ne", "cpu_and_gpu", "all"))
    ap.add_argument("--new-units", default="cpu_and_ne", choices=("cpu_and_ne", "cpu_and_gpu", "all"))
    ap.add_argument("--swap-growth-mb", type=float, default=3072.0)
    ap.add_argument("--swap-max-pct", type=float, default=0.0)
    ap.add_argument("--rss-max-gb", type=float, default=12.0)
    ap.add_argument("--disk-floor-gb", type=float, default=8.0)
    ap.add_argument("--keep", action="store_true", help="coreml: keep the Fill, Prompt and Step packages")
    a = ap.parse_args()
    if a.command in ("trace", "validate") and not a.published:
        fx.die(f"{a.command} needs --published")
    logging.basicConfig(level=logging.INFO, format="%(message)s", stream=sys.stdout)
    COMMANDS[a.command](a)


if __name__ == "__main__":
    main()
