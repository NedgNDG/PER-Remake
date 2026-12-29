import com.sun.media.sound.AudioSynthesizer;

import javax.sound.midi.*;
import javax.sound.sampled.*;
import java.io.*;
import java.nio.file.*;
import java.util.*;

/**
 * Offline renderer for Playman Extreme Running Remake (BYOJ).
 * Renders track_00.mid .. track_16.mid from args[0] to 32 kHz 16-bit stereo PCM WAV in args[1]
 * using JDK Gervill AudioSynthesizer + Windows gm.dls (or default JVM soundbank fallback).
 *
 * Requires on JDK 9+:
 *   --add-exports java.desktop/com.sun.media.sound=ALL-UNNAMED
 */
public class RenderMidiToWav {
    private static final float SAMPLE_RATE = 32000f;
    private static final String GM_DLS = "C:\\Windows\\System32\\drivers\\gm.dls";

    private static void sendSequence(Sequence seq, Receiver recv) throws Exception {
        float divType = seq.getDivisionType();
        if (divType != Sequence.PPQ) {
            throw new IllegalArgumentException("Unsupported MIDI division type: " + divType);
        }
        int ppqn = seq.getResolution();
        List<MidiEvent> events = new ArrayList<>();
        for (Track t : seq.getTracks()) {
            for (int i = 0; i < t.size(); i++) {
                events.add(t.get(i));
            }
        }
        events.sort(Comparator.comparingLong(MidiEvent::getTick));

        double tempoUs = 500000.0; // default 120 BPM
        long prevTick = 0;
        double currentUs = 0.0;
        for (MidiEvent ev : events) {
            long tick = ev.getTick();
            if (tick > prevTick) {
                currentUs += (tick - prevTick) * (tempoUs / ppqn);
                prevTick = tick;
            }
            MidiMessage msg = ev.getMessage();
            if (msg instanceof MetaMessage meta) {
                if (meta.getType() == 0x51 && meta.getData().length == 3) {
                    byte[] d = meta.getData();
                    tempoUs = ((d[0] & 0xFF) << 16) | ((d[1] & 0xFF) << 8) | (d[2] & 0xFF);
                }
            } else {
                recv.send(msg, (long) currentUs);
            }
        }
    }

    private static byte[] trimTrailingSilence(byte[] pcm, int frameSize, float sampleRate, double keepTailSec) {
        int totalFrames = pcm.length / frameSize;
        int lastLoud = 0;
        for (int f = totalFrames - 1; f >= 0; f--) {
            int off = f * frameSize;
            short l = (short) ((pcm[off] & 0xFF) | (pcm[off + 1] << 8));
            short r = (short) ((pcm[off + 2] & 0xFF) | (pcm[off + 3] << 8));
            if (Math.abs(l) > 64 || Math.abs(r) > 64) {
                lastLoud = f;
                break;
            }
        }
        int keepFrames = Math.min(totalFrames, lastLoud + (int) Math.ceil(sampleRate * keepTailSec));
        return Arrays.copyOf(pcm, Math.max(frameSize * 100, keepFrames * frameSize));
    }

    private static void normalizeAndFade(byte[] pcm, int frameSize, boolean fadeEnd) {
        int totalFrames = pcm.length / frameSize;
        int peak = 1;
        for (int i = 0; i < pcm.length; i += 2) {
            short s = (short) ((pcm[i] & 0xFF) | (pcm[i + 1] << 8));
            int a = Math.abs(s);
            if (a > peak) peak = a;
        }
        double targetPeak = 28000.0; // -1.3 dBFS headroom
        double gain = Math.min(3.5, targetPeak / peak);
        int fadeInFrames = Math.min(totalFrames / 10, (int) (SAMPLE_RATE * 0.002));
        int fadeOutFrames = fadeEnd ? Math.min(totalFrames / 10, (int) (SAMPLE_RATE * 0.015)) : 0;

        for (int f = 0; f < totalFrames; f++) {
            double env = 1.0;
            if (f < fadeInFrames) env = f / (double) fadeInFrames;
            if (fadeOutFrames > 0 && f >= totalFrames - fadeOutFrames) {
                env = Math.min(env, (totalFrames - 1 - f) / (double) fadeOutFrames);
            }
            double mul = gain * env;
            int off = f * frameSize;
            for (int c = 0; c < 2; c++) {
                int p = off + c * 2;
                short s = (short) ((pcm[p] & 0xFF) | (pcm[p + 1] << 8));
                int v = (int) Math.round(s * mul);
                if (v > 32767) v = 32767;
                if (v < -32768) v = -32768;
                pcm[p] = (byte) (v & 0xFF);
                pcm[p + 1] = (byte) ((v >> 8) & 0xFF);
            }
        }
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 2) {
            System.err.println("Usage: RenderMidiToWav <midi_dir> <wav_out_dir>");
            System.exit(1);
        }
        Path midiDir = Paths.get(args[0]);
        Path outDir = Paths.get(args[1]);
        Files.createDirectories(outDir);

        List<Path> midiFiles = new ArrayList<>();
        for (int idx = 0; idx < 17; idx++) {
            Path midPath = midiDir.resolve(String.format("track_%02d.mid", idx));
            if (!Files.isRegularFile(midPath)) {
                throw new FileNotFoundException("Missing MIDI file: " + midPath);
            }
            midiFiles.add(midPath);
        }

        Soundbank soundbank = null;
        File gmDlsFile = new File(GM_DLS);
        if (gmDlsFile.isFile()) {
            try {
                soundbank = MidiSystem.getSoundbank(gmDlsFile);
                System.out.println("Loaded Soundbank: " + soundbank.getName()
                        + " (" + soundbank.getInstruments().length + " instruments) from " + GM_DLS);
            } catch (Exception e) {
                System.out.println("Warning: could not load " + GM_DLS + " (" + e.getMessage()
                        + "), falling back to default JVM soundbank.");
            }
        } else {
            System.out.println("gm.dls not found; using default JVM soundbank.");
        }

        AudioFormat format = new AudioFormat(SAMPLE_RATE, 16, 2, true, false);
        int frameSize = format.getFrameSize();

        for (int idx = 0; idx < midiFiles.size(); idx++) {
            byte[] midiBytes = Files.readAllBytes(midiFiles.get(idx));
            Sequence seq = MidiSystem.getSequence(new ByteArrayInputStream(midiBytes));
            boolean isSfx = (idx >= 1 && idx <= 3);
            double seqSec = seq.getMicrosecondLength() / 1_000_000.0;
            double renderSec = isSfx ? Math.max(0.8, seqSec + 0.6) : seqSec;

            Synthesizer rawSynth = MidiSystem.getSynthesizer();
            if (!(rawSynth instanceof AudioSynthesizer synth)) {
                throw new IllegalStateException("Default synthesizer is not AudioSynthesizer: " + rawSynth);
            }
            Map<String, Object> info = new HashMap<>();
            info.put("interpolation", "cubic");
            info.put("max polyphony", 64);
            AudioInputStream ais = synth.openStream(format, info);
            if (soundbank != null) {
                synth.unloadAllInstruments(synth.getDefaultSoundbank());
                synth.loadAllInstruments(soundbank);
            }

            Receiver recv = synth.getReceiver();
            sendSequence(seq, recv);

            long totalFrames = (long) Math.ceil(renderSec * SAMPLE_RATE);
            int totalBytes = (int) (totalFrames * frameSize);
            byte[] pcm = new byte[totalBytes];
            int pos = 0;
            while (pos < totalBytes) {
                int read = ais.read(pcm, pos, Math.min(16384, totalBytes - pos));
                if (read <= 0) break;
                pos += read;
            }
            recv.close();
            ais.close();
            synth.close();

            if (isSfx) {
                pcm = trimTrailingSilence(pcm, frameSize, SAMPLE_RATE, 0.25);
            }
            normalizeAndFade(pcm, frameSize, isSfx);

            Path wavPath = outDir.resolve(String.format("track_%02d.wav", idx));
            try (AudioInputStream wavStream = new AudioInputStream(
                    new ByteArrayInputStream(pcm), format, pcm.length / frameSize)) {
                AudioSystem.write(wavStream, AudioFileFormat.Type.WAVE, wavPath.toFile());
            }
            System.out.printf("Rendered track_%02d.wav: %.2fs (%d bytes)%n",
                    idx, (pcm.length / frameSize) / SAMPLE_RATE, Files.size(wavPath));
        }
        System.out.println("ALL 17 WAV TRACKS RENDERED!");
    }
}
