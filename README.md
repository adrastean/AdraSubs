# AdraSubs

Aşama 1, Rust çekirdeğinin karşılama metnini ve sürümünü UniFFI üzerinden SwiftUI ekranında gösterir. Hedef iOS 16.0 veya üzeri bir iPhone’dur.

## Windows üzerinden derleme

1. GitHub’da **Actions** sekmesinden **AdraSubs iOS** çalışmasını açın. Elle başlatmak için **Run workflow** düğmesini kullanın.
2. Başarılı çalışmanın **Artifacts** bölümünden **AdraSubs-unsigned-ipa** arşivini indirin. ZIP dosyasını açıp **AdraSubs-unsigned.ipa** dosyasını çıkarın.

## iPhone’a kurulum

1. iPhone’u USB ile Windows bilgisayara bağlayın, kilidini açın ve bilgisayara güvenin.
2. Aşağıdaki yöntemlerden birini seçin. Kurulum aracı IPA dosyasını Apple hesabınızla imzalar.
   - **Sideloadly** uygulamasında iPhone’u seçin, IPA dosyasını sürükleyin, Apple hesabınızı girin ve **Start** düğmesine basın.
   - **AltStore** için Windows’ta AltServer üzerinden iPhone’a AltStore’u kurun. IPA dosyasını iPhone’daki Dosyalar uygulamasına aktarın. AltServer açıkken AltStore’da **My Apps** bölümündeki **+** düğmesine dokunun ve IPA dosyasını seçin.
3. iPhone isterse geliştirici profiline güvenin ve **Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu** seçeneğini etkinleştirin.
4. AdraSubs’u açın ve arayüz dilini seçin.
