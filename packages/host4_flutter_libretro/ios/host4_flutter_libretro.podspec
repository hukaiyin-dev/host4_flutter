Pod::Spec.new do |s|
  s.name             = 'host4_flutter_libretro'
  s.version          = '0.0.1'
  s.summary          = 'Native libretro runtime for Flutter.'
  s.description      = 'Runs bundled libretro cores with Flutter texture, audio, input, and state support.'
  s.homepage         = 'http://example.com'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Host4' => 'dev@example.com' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*.{h,m}'
  s.vendored_frameworks = 'Frameworks/RetroArchRuntime.xcframework'
  s.dependency 'Flutter'
  s.frameworks = ['AVFoundation', 'CoreVideo', 'OpenGLES']
  s.platform = :ios, '15.0'
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386'
  }
end
