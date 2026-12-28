// Aparelho do iPad (ADR-008). AVAudioSession pede 48 kHz e o buffer; um AudioUnit RemoteIO
// entrega o callback de tempo real. O callback é uma função C: nada de Objective-C, alocação
// ou trava dentro dele.
#include "ios_device.h"

#import <AVFoundation/AVFoundation.h>
#import <AudioToolbox/AudioToolbox.h>

#include <algorithm>
#include <atomic>
#include <array>
#include <cmath>
#include <cstring>
#include <memory>

#include "device.h"

namespace playvs::ios_device {
namespace {

constexpr UInt32 kMaxFrames = 4096;  // maior fatia que o RemoteIO entrega
constexpr int kMaxChannels = 8;

std::string toStd(NSString* s) { return s == nil ? std::string() : std::string([s UTF8String]); }

std::string currentOutputName() {
  AVAudioSessionRouteDescription* route = [AVAudioSession sharedInstance].currentRoute;
  NSString* name = route.outputs.count > 0 ? route.outputs[0].portName : nil;
  return name == nil ? std::string("Saída padrão") : toStd(name);
}

class IosDevice final : public Device {
 public:
  ~IosDevice() override { close(); }

  pv_result open(const DeviceRequest& req, DeviceInfo& granted, std::string* error) override {
    @autoreleasepool {
      if (req.inputChannels > 0) {
        if (error != nullptr) *error = "o teste de retorno com entrada só roda no Windows";
        return PV_ERR_DEVICE;
      }
      AVAudioSession* session = [AVAudioSession sharedInstance];
      NSError* err = nil;
      if (![session setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:&err]) {
        return fail(error, "AVAudioSession: categoria recusada", err);
      }
      [session setPreferredSampleRate:(double)req.sampleRate error:nil];
      [session setPreferredIOBufferDuration:(double)req.bufferFrames / (double)req.sampleRate error:nil];
      if (![session setActive:YES error:&err]) return fail(error, "AVAudioSession: não ativou", err);
      active_ = true;

      const double rate = session.sampleRate;
      const int outCh = std::min<int>((int)session.outputNumberOfChannels, kMaxChannels);
      granted.name = currentOutputName();
      granted.sampleRate = (uint32_t)std::lround(rate);
      granted.bufferFrames = (uint32_t)std::lround(session.IOBufferDuration * rate);
      granted.maxBufferFrames = kMaxFrames;
      granted.outputChannels = outCh;
      granted.inputChannels = 0;
      granted.outputLatencyFrames = (int32_t)std::lround(session.outputLatency * rate);
      granted.inputLatencyFrames = 0;
      if (granted.sampleRate != req.sampleRate || outCh < 2) {
        // O motor recusa a taxa diferente e a saída com menos de 2 canais, com a mensagem dele.
        return PV_OK;
      }
      outChannels_ = outCh;
      return createUnit(rate, error);
    }
  }

  pv_result start(DeviceCallback* callback) override {
    @autoreleasepool {
      if (unit_ == nullptr) return PV_ERR_STATE;
      callback_.store(callback, std::memory_order_release);
      AVAudioSession* session = [AVAudioSession sharedInstance];
      callback->deviceStarting((uint32_t)std::lround(session.sampleRate),
                               (uint32_t)std::lround(session.IOBufferDuration * session.sampleRate));
      observe();
      if (AudioOutputUnitStart(unit_) != noErr) return PV_ERR_DEVICE;
      running_ = true;
      return PV_OK;
    }
  }

  void stop() override {
    if (unit_ != nullptr && running_) AudioOutputUnitStop(unit_);
    running_ = false;
    unobserve();
    callback_.store(nullptr, std::memory_order_release);
  }

  void close() override {
    @autoreleasepool {
      stop();
      if (unit_ != nullptr) {
        AudioUnitUninitialize(unit_);
        AudioComponentInstanceDispose(unit_);
        unit_ = nullptr;
      }
      if (active_) {
        [[AVAudioSession sharedInstance] setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation
                                              error:nil];
        active_ = false;
      }
    }
  }

 private:
  static pv_result fail(std::string* error, const char* what, NSError* err) {
    if (error != nullptr) *error = std::string(what) + (err != nil ? ": " + toStd(err.localizedDescription) : "");
    return PV_ERR_DEVICE;
  }

  pv_result createUnit(double rate, std::string* error) {
    AudioComponentDescription desc{};
    desc.componentType = kAudioUnitType_Output;
    desc.componentSubType = kAudioUnitSubType_RemoteIO;
    desc.componentManufacturer = kAudioUnitManufacturer_Apple;
    AudioComponent comp = AudioComponentFindNext(nullptr, &desc);
    if (comp == nullptr || AudioComponentInstanceNew(comp, &unit_) != noErr) {
      if (error != nullptr) *error = "RemoteIO indisponível";
      return PV_ERR_DEVICE;
    }
    AudioStreamBasicDescription fmt{};
    fmt.mSampleRate = rate;
    fmt.mFormatID = kAudioFormatLinearPCM;
    fmt.mFormatFlags = kAudioFormatFlagsNativeFloatPacked | kAudioFormatFlagIsNonInterleaved;
    fmt.mFramesPerPacket = 1;
    fmt.mChannelsPerFrame = (UInt32)outChannels_;
    fmt.mBitsPerChannel = 32;
    fmt.mBytesPerFrame = 4;
    fmt.mBytesPerPacket = 4;
    AURenderCallbackStruct cb{&IosDevice::render, this};
    UInt32 maxFrames = kMaxFrames;
    if (AudioUnitSetProperty(unit_, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof fmt) != noErr ||
        AudioUnitSetProperty(unit_, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb) !=
            noErr ||
        AudioUnitSetProperty(unit_, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maxFrames,
                             sizeof maxFrames) != noErr ||
        AudioUnitInitialize(unit_) != noErr) {
      if (error != nullptr) *error = "RemoteIO: formato recusado";
      AudioComponentInstanceDispose(unit_);
      unit_ = nullptr;
      return PV_ERR_DEVICE;
    }
    return PV_OK;
  }

  static OSStatus render(void* ref, AudioUnitRenderActionFlags*, const AudioTimeStamp*, UInt32, UInt32 frames,
                         AudioBufferList* io) {
    auto* self = static_cast<IosDevice*>(ref);
    DeviceCallback* cb = self->callback_.load(std::memory_order_acquire);
    const UInt32 n = io->mNumberBuffers;
    if (cb == nullptr || n > (UInt32)kMaxChannels || frames > kMaxFrames) {
      for (UInt32 i = 0; i < n; ++i) std::memset(io->mBuffers[i].mData, 0, io->mBuffers[i].mDataByteSize);
      return noErr;
    }
    float* outs[kMaxChannels];
    for (UInt32 i = 0; i < n; ++i) outs[i] = static_cast<float*>(io->mBuffers[i].mData);
    cb->deviceAudio(nullptr, 0, outs, (int32_t)n, frames);
    return noErr;
  }

  void observe() {
    if (observers_ != nil) return;
    NSMutableArray* list = [NSMutableArray array];
    NSNotificationCenter* nc = [NSNotificationCenter defaultCenter];
    std::atomic<DeviceCallback*>* slot = &callback_;
    IosDevice* self = this;
    id a = [nc addObserverForName:AVAudioSessionInterruptionNotification
                           object:nil
                            queue:nil
                       usingBlock:^(NSNotification* n) {
                         NSNumber* t = n.userInfo[AVAudioSessionInterruptionTypeKey];
                         if (t.unsignedIntegerValue == AVAudioSessionInterruptionTypeEnded) {
                           // Acabou a interrupção (chamada, Siri...): reativa a sessão e religa a saída.
                           [[AVAudioSession sharedInstance] setActive:YES error:nil];
                           if (self->unit_ != nullptr && self->running_) AudioOutputUnitStart(self->unit_);
                           return;
                         }
                         if (t.unsignedIntegerValue != AVAudioSessionInterruptionTypeBegan) return;
                         if (DeviceCallback* cb = slot->load()) cb->deviceError("o iPad interrompeu o áudio");
                       }];
    id b = [nc addObserverForName:AVAudioSessionRouteChangeNotification
                           object:nil
                            queue:nil
                       usingBlock:^(NSNotification* n) {
                         NSNumber* r = n.userInfo[AVAudioSessionRouteChangeReasonKey];
                         if (r.unsignedIntegerValue != AVAudioSessionRouteChangeReasonOldDeviceUnavailable) return;
                         if (DeviceCallback* cb = slot->load()) cb->deviceError("a interface de áudio foi desconectada");
                       }];
    [list addObject:a];
    [list addObject:b];
    observers_ = list;
  }

  void unobserve() {
    if (observers_ == nil) return;
    for (id o in observers_) [[NSNotificationCenter defaultCenter] removeObserver:o];
    observers_ = nil;
  }

  AudioUnit unit_ = nullptr;
  int outChannels_ = 2;
  bool active_ = false;
  bool running_ = false;
  std::atomic<DeviceCallback*> callback_{nullptr};
  NSMutableArray* observers_ = nil;
};

std::unique_ptr<Device> make(int32_t type) {
  if (type != PV_DEVICE_IOS) return nullptr;
  return std::make_unique<IosDevice>();
}

}  // namespace

void registerIosDevice() { registerDeviceFactory(&make); }

std::vector<std::string> listDevices(int32_t type, int32_t* defaultIndex) {
  std::vector<std::string> out;
  if (defaultIndex != nullptr) *defaultIndex = -1;
  if (type != PV_DEVICE_IOS) return out;
  @autoreleasepool {
    // A sessão precisa estar ativa para a rota mostrar a interface USB.
    AVAudioSession* session = [AVAudioSession sharedInstance];
    [session setCategory:AVAudioSessionCategoryPlayback error:nil];
    [session setActive:YES error:nil];
    out.push_back(currentOutputName());
    if (defaultIndex != nullptr) *defaultIndex = 0;
  }
  return out;
}

}  // namespace playvs::ios_device
