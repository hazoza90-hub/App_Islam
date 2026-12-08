import 'adhan_audio_config.dart';

class SheikhAdhan {
  final String id;
  final String name;
  final String url;
  final String description;
  final String imageUrl;
  final String localSoundName;

  const SheikhAdhan({
    required this.id,
    required this.name,
    required this.url,
    required this.description,
    required this.imageUrl,
    required this.localSoundName,
  });
}

const sheikhsAdhanData = <SheikhAdhan>[
  SheikhAdhan(
    id: 'sheikh_alefasi',
    name: 'sheikhAlafasy',
    url: '$adhanAudioBaseUrl/alefasi.mp3',
    description: '',
    imageUrl: 'https://i.pinimg.com/736x/95/7b/d2/957bd24465492c83d9b50fe0df761436.jpg',
    localSoundName: 'alefasi',
  ),
  SheikhAdhan(
    id: 'sheikh_nasser_elkatami',
    name: 'sheikhNasser',
    url: '$adhanAudioBaseUrl/nasser.mp3',
    description: '',
    imageUrl: 'https://i.pinimg.com/736x/0c/89/82/0c898289cc93a09fa3b1e7a3fc45d410.jpg',
    localSoundName: 'nasser',
  ),
  SheikhAdhan(
    id: 'ahmed_elemadi',
    name: 'sheikhAhmedElemadi',
    url: '$adhanAudioBaseUrl/ahmed_elemadi.mp3',
    description: '',
    imageUrl: '',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'ahmed_eltarabolsi_qwiet',
    name: 'sheikhAhmedEltarabolsi',
    url: '$adhanAudioBaseUrl/ahmed_eltarabolsi_qwiet.mp3',
    description: '',
    imageUrl: 'https://alziadiq8.com/wp-content/uploads/2023/03/unnamed-file-1024x576.jpg',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'anwar_doman_turkey',
    name: 'sheikhAnwarDoman',
    url: '$adhanAudioBaseUrl/anwar_doman_turkey.mp3',
    description: '',
    imageUrl: 'https://i.ytimg.com/vi/xNhZFmLhgM4/oar2.jpg?sqp=-oaymwEkCJIDENAFSFqQAgHyq4qpAxMIARUAAAAAJQAAyEI9AICiQ3gB&rs=AOn4CLCodyYJuQLazWj8QETBayVpE3tAEw',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'essam-bikhari_madina',
    name: 'sheikhEssamBokhari',
    url: '$adhanAudioBaseUrl/essam-bikhari_madina.mp3',
    description: '',
    imageUrl: 'https://i.ytimg.com/vi/SYhPPT7ps0Q/maxresdefault.jpg',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'gorgia',
    name: 'adhanGeorgia',
    url: '$adhanAudioBaseUrl/gorgia.mp3',
    description: '',
    imageUrl: 'https://img.freepik.com/fotos-premium/mezquita-narikala-jumah-famosos-balcones-coloridos-antiguo-distrito-historico-abanotubani-exterior-bano-publico-azufre-tbilisi-georgia-buen-ejemplo-estilo-arquitectonico-islamico_180731-6092.jpg',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'mohamed_naser_elden_elaalbani',
    name: 'sheikhAlAlbani',
    url: '$adhanAudioBaseUrl/mohamed_naser_elden_elaalbani.mp3',
    description: '',
    imageUrl: 'https://tipyan.com/wp-content/uploads/2017/04/%D8%A7%D9%84%D8%B4%D9%8A%D8%AE-%D9%86%D8%A7%D8%B5%D8%B1-%D8%A7%D9%84%D8%AF%D9%8A%D9%86-%D8%A7%D9%84%D8%A3%D9%84%D8%A8%D8%A7%D9%86%D9%8A.jpg',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'nagi_kazaz',
    name: 'sheikhNagiKazaz',
    url: '$adhanAudioBaseUrl/nagi_kazaz.mp3',
    description: '',
    imageUrl: 'https://i.ytimg.com/vi/u4qCQQQ_ptA/maxresdefault.jpg',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'pakistan',
    name: 'adhanPakistan',
    url: '$adhanAudioBaseUrl/pakistan.mp3',
    description: '',
    imageUrl: 'https://tse4.mm.bing.net/th/id/OIP.hhUNWZUqXk7PpfrP3q7arQHaEV?rs=1&pid=ImgDetMain&o=7&rm=3',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'waleed_mehsas',
    name: 'adhanWaleedMehsas',
    url: '$adhanAudioBaseUrl/waleed_mehsas.mp3',
    description: '',
    imageUrl: 'https://i.ytimg.com/vi/8pgwfGErDXY/maxresdefault.jpg?sqp=-oaymwEmCIAKENAF8quKqQMa8AEB-AH-CYAC0AWKAgwIABABGGUgZShlMA8=&rs=AOn4CLBOYEFHDU_yBssAaBV-1XsLsV2H8Q',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'waleed_mehsas2',
    name: 'adhanWaleedMehsas2',
    url: '$adhanAudioBaseUrl/waleed_mehsas_algeria.mp3',
    description: '',
    imageUrl: 'https://tse2.mm.bing.net/th/id/OIP.QkDIGMEy_0CHN8qukjdlAQHaEo?rs=1&pid=ImgDetMain&o=7&rm=3',
    localSoundName: '',
  ),
  SheikhAdhan(
    id: 'yaser_eldosari',
    name: 'sheikhYasserAldosari',
    url: '$adhanAudioBaseUrl/yaser_eldosari.mp3',
    description: '',
    imageUrl: 'https://i.pinimg.com/736x/d0/8b/ff/d08bff3d6037e440bbf3ea4e4a5cd630.jpg',
    localSoundName: '',
  ),
];
