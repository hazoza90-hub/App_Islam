import 'adhan_audio_config.dart';

class IqamaSound {
  final String id;
  final String name;
  final String description;
  final String url;
  final bool isBuiltIn;

  const IqamaSound({
    required this.id,
    required this.name,
    required this.description,
    required this.url,
    this.isBuiltIn = false,
  });
}

final List<IqamaSound> iqamaCatalog = [
  IqamaSound(
    id: 'iqama1',
    name: 'iqamaName1',
    description: 'iqamaDesc1',
    url: '$iqamaAudioBaseUrl/iqama1.mp3',
    isBuiltIn: true,
  ),
  IqamaSound(
    id: 'iqama2',
    name: 'iqamaName2',
    description: 'iqamaDesc2',
    url: '$iqamaAudioBaseUrl/iqama2.mp3',
  ),
  IqamaSound(
    id: 'iqama3',
    name: 'iqamaName3',
    description: 'iqamaDesc3',
    url: '$iqamaAudioBaseUrl/iqama3.mp3',
  ),
];
