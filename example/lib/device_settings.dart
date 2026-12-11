// SPDX-License-Identifier: Apache-2.0
import 'package:flutter_cyanbridge/flutter_cyanbridge.dart';
import 'package:material_ui/material_ui.dart';

typedef RunDeviceAction = Future<void> Function(
  String label,
  Future<void> Function() action,
);

/// Drafts belong to one connected unit. The parent replaces this widget's key on disconnect.
class DeviceSettings extends StatefulWidget {
  const DeviceSettings({
    required this.bridge,
    required this.commands,
    required this.enabled,
    required this.run,
    required this.result,
    super.key,
  });
  final CyanBridge bridge;
  final Set<DeviceCommand> commands;
  final bool enabled;
  final RunDeviceAction run;
  final void Function(String) result;
  @override
  State<DeviceSettings> createState() => _DeviceSettingsState();
}

class _DeviceSettingsState extends State<DeviceSettings> {
  GlassesVolume? _volume;
  AiSpeakMode? _aiMode;
  bool supports(DeviceCommand command) =>
      widget.enabled && widget.commands.contains(command);

  Future<void> _readVolume() async {
    setState(() => _volume = null);
    final volume = await widget.bridge.getVolume();
    if (!mounted) return;
    setState(() => _volume = volume);
    widget.result(
      'Volume read: music ${volume.music.current}, call ${volume.call.current}, system ${volume.system.current}; mode ${volume.mode.name}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final volume = _volume;
    Widget button(String label, Future<void> Function() action, bool enabled) =>
        OutlinedButton(
          onPressed: enabled ? () => widget.run(label, action) : null,
          child: Text(label),
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Settings', style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Read the connected unit before editing. Writes are explicit and followed by fresh readback. Restore original values after validation.',
        ),
        button('Read volume', _readVolume, supports(DeviceCommand.getVolume)),
        if (volume != null) ...[
          DropdownButtonFormField<VolumeMode>(
            key: ValueKey(volume.mode),
            initialValue: volume.mode,
            decoration: const InputDecoration(labelText: 'Volume channel'),
            isExpanded: true,
            items: [
              for (final mode in VolumeMode.values)
                DropdownMenuItem(value: mode, child: Text(mode.name)),
            ],
            onChanged: supports(DeviceCommand.setVolume)
                ? (mode) => setState(
                    () => _volume = GlassesVolume(
                      mode: mode!,
                      music: volume.music,
                      call: volume.call,
                      system: volume.system,
                    ),
                  )
                : null,
          ),
          for (final channel in [
            ('Music', volume.music),
            ('Call', volume.call),
            ('System', volume.system),
          ]) ...[
            Text(
              '${channel.$1}: ${channel.$2.current} (${channel.$2.min}–${channel.$2.max})',
            ),
            Slider(
              label: '${channel.$1} ${channel.$2.current}',
              value: channel.$2.current.toDouble(),
              min: channel.$2.min.toDouble(),
              max: channel.$2.max.toDouble(),
              divisions: channel.$2.max > channel.$2.min
                  ? channel.$2.max - channel.$2.min
                  : null,
              onChanged:
                  supports(DeviceCommand.setVolume) &&
                      channel.$2.max > channel.$2.min
                  ? (value) => setState(() {
                      final range = channel.$2.withCurrent(value.round());
                      _volume = GlassesVolume(
                        mode: volume.mode,
                        music: channel.$1 == 'Music' ? range : volume.music,
                        call: channel.$1 == 'Call' ? range : volume.call,
                        system: channel.$1 == 'System' ? range : volume.system,
                      );
                    })
                  : null,
            ),
          ],
        ],
        button(
          'Apply volume and read back',
          () async {
            final requested = _volume!;
            try {
              await widget.bridge.setVolume(requested);
              if (mounted) await _readVolume();
            } catch (_) {
              if (mounted) setState(() => _volume = null);
              rethrow;
            }
          },
          volume != null &&
              supports(DeviceCommand.setVolume) &&
              supports(DeviceCommand.getVolume),
        ),
        RecordingControl(
          label: 'Video',
          enabled: supports(DeviceCommand.getVideoSettings),
          writable: supports(DeviceCommand.setVideoSettings),
          read: widget.bridge.getVideoSettings,
          write: widget.bridge.setVideoSettings,
          run: widget.run,
          result: widget.result,
        ),
        RecordingControl(
          label: 'Audio',
          enabled: supports(DeviceCommand.getAudioSettings),
          writable: supports(DeviceCommand.setAudioSettings),
          read: widget.bridge.getAudioSettings,
          write: widget.bridge.setAudioSettings,
          run: widget.run,
          result: widget.result,
        ),
        BooleanControl(
          label: 'Voice wakeup',
          enabled: supports(DeviceCommand.getVoiceWakeup),
          writable: supports(DeviceCommand.setVoiceWakeup),
          read: widget.bridge.getVoiceWakeup,
          write: widget.bridge.setVoiceWakeup,
          run: widget.run,
          result: widget.result,
        ),
        BooleanControl(
          label: 'Wearing detection',
          enabled: supports(DeviceCommand.getWearingDetection),
          writable: supports(DeviceCommand.setWearingDetection),
          read: widget.bridge.getWearingDetection,
          write: widget.bridge.setWearingDetection,
          run: widget.run,
          result: widget.result,
        ),
        const Divider(height: 32),
        const Text(
          'iOS QCSDK controls',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const Text(
          'Android’s bundled SDK has no verified acknowledged equivalents. Disabled controls remain visible. A heartbeat is one-shot; AI hints do not start a speech service.',
        ),
        BooleanControl(
          label: 'Device Bluetooth',
          enabled: supports(DeviceCommand.getDeviceBluetoothEnabled),
          writable: supports(DeviceCommand.setDeviceBluetoothEnabled),
          read: widget.bridge.getDeviceBluetoothEnabled,
          write: widget.bridge.setDeviceBluetoothEnabled,
          confirmDisable: true,
          run: widget.run,
          result: widget.result,
        ),
        button('Send voice heartbeat', () async {
          await widget.bridge.sendVoiceHeartbeat();
          widget.result('Voice heartbeat acknowledged.');
        }, supports(DeviceCommand.sendVoiceHeartbeat)),
        DropdownButtonFormField<AiSpeakMode>(
          initialValue: _aiMode,
          decoration: const InputDecoration(
            labelText: 'AI speaking-state hint',
          ),
          isExpanded: true,
          items: [
            for (final mode in AiSpeakMode.values)
              DropdownMenuItem(
                value: mode,
                child: Text('${mode.name} (${mode.code})'),
              ),
          ],
          onChanged: supports(DeviceCommand.setAiSpeakMode)
              ? (value) => setState(() => _aiMode = value)
              : null,
        ),
        button('Send AI speaking-state hint', () async {
          await widget.bridge.setAiSpeakMode(_aiMode!);
          widget.result('AI speaking-state hint acknowledged.');
        }, _aiMode != null && supports(DeviceCommand.setAiSpeakMode)),
      ],
    );
  }
}

class RecordingControl extends StatefulWidget {
  const RecordingControl({
    required this.label,
    required this.enabled,
    required this.writable,
    required this.read,
    required this.write,
    required this.run,
    required this.result,
    super.key,
  });
  final String label;
  final bool enabled, writable;
  final Future<RecordingSettings> Function() read;
  final Future<void> Function(RecordingSettings) write;
  final RunDeviceAction run;
  final void Function(String) result;
  @override
  State<RecordingControl> createState() => _RecordingControlState();
}

class _RecordingControlState extends State<RecordingControl> {
  final _duration = TextEditingController(), _angle = TextEditingController();
  final _form = GlobalKey<FormState>();
  RecordingSettings? _readback;
  Future<void> _read() async {
    setState(() => _readback = null);
    final value = await widget.read();
    if (!mounted) return;
    setState(() {
      _readback = value;
      _duration.text = '${value.durationSeconds}';
      _angle.text = value.angle?.toString() ?? '';
    });
    widget.result(
      '${widget.label} readback: ${value.durationSeconds}s; angle ${value.angle ?? 'unreported (default only)'}.',
    );
  }

  @override
  void dispose() {
    _duration.dispose();
    _angle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Form(
    key: _form,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: widget.enabled
              ? () => widget.run(
                  'Read ${widget.label.toLowerCase()} settings',
                  _read,
                )
              : null,
          child: Text('Read ${widget.label.toLowerCase()} settings'),
        ),
        TextFormField(
          controller: _duration,
          enabled: widget.writable && _readback != null,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: '${widget.label} duration (seconds, 1–65535)',
          ),
          validator: (value) {
            final n = int.tryParse(value ?? '');
            return n == null || n < 1 || n > 65535
                ? 'Enter a whole number from 1 to 65535.'
                : null;
          },
        ),
        TextFormField(
          controller: _angle,
          enabled: widget.writable && _readback?.angle != null,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: '${widget.label} angle (vendor byte, 0–255)',
            helperText: _readback != null && _readback!.angle == null
                ? 'Unreported by this SDK; write keeps the default angle.'
                : null,
          ),
          validator: (value) {
            if (_readback?.angle == null) return null;
            final n = int.tryParse(value ?? '');
            return n == null || n < 0 || n > 255
                ? 'Enter a whole number from 0 to 255.'
                : null;
          },
        ),
        OutlinedButton(
          onPressed: widget.enabled && widget.writable && _readback != null
              ? () {
                  if (!_form.currentState!.validate()) return;
                  final requested = RecordingSettings(
                    durationSeconds: int.parse(_duration.text),
                    angle: _readback!.angle == null
                        ? null
                        : int.parse(_angle.text),
                  );
                  widget.run(
                    'Apply ${widget.label.toLowerCase()} settings',
                    () async {
                      try {
                        await widget.write(requested);
                        if (mounted) await _read();
                      } catch (_) {
                        if (mounted) setState(() => _readback = null);
                        rethrow;
                      }
                    },
                  );
                }
              : null,
          child: Text(
            'Apply ${widget.label.toLowerCase()} settings and read back',
          ),
        ),
      ],
    ),
  );
}

class BooleanControl extends StatefulWidget {
  const BooleanControl({
    required this.label,
    required this.enabled,
    required this.writable,
    required this.read,
    required this.write,
    required this.run,
    required this.result,
    this.confirmDisable = false,
    super.key,
  });
  final String label;
  final bool enabled, writable, confirmDisable;
  final Future<bool> Function() read;
  final Future<void> Function(bool) write;
  final RunDeviceAction run;
  final void Function(String) result;
  @override
  State<BooleanControl> createState() => _BooleanControlState();
}

class _BooleanControlState extends State<BooleanControl> {
  bool? _value;
  Future<void> _read() async {
    setState(() => _value = null);
    final value = await widget.read();
    if (!mounted) return;
    setState(() => _value = value);
    widget.result(
      '${widget.label} readback: ${value ? 'enabled' : 'disabled'}.',
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton(
        onPressed: widget.enabled
            ? () => widget.run('Read ${widget.label.toLowerCase()}', _read)
            : null,
        child: Text('Read ${widget.label.toLowerCase()}'),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(widget.label),
        subtitle: Text(
          _value == null
              ? 'Read the device before changing this switch.'
              : 'Last readback: ${_value! ? 'enabled' : 'disabled'}',
        ),
        value: _value ?? false,
        onChanged: widget.enabled && widget.writable && _value != null
            ? (value) async {
                if (widget.confirmDisable && !value) {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: const Text('Disable device Bluetooth?'),
                      content: const Text(
                        'This may disconnect before acknowledgment and return an error. Have the device’s documented re-enable procedure available. Phone Bluetooth permission is separate.',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: const Text('Keep enabled'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(context, true),
                          child: const Text('Disable device Bluetooth'),
                        ),
                      ],
                    ),
                  );
                  if (confirm != true || !mounted) return;
                }
                if (!mounted || !widget.enabled || !widget.writable) return;
                await widget.run('Set ${widget.label.toLowerCase()}', () async {
                  try {
                    await widget.write(value);
                    if (mounted) await _read();
                  } catch (_) {
                    if (mounted) setState(() => _value = null);
                    rethrow;
                  }
                });
              }
            : null,
      ),
    ],
  );
}
