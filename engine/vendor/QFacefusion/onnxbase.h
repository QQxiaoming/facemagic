#ifndef ONNX_BASE
#define ONNX_BASE

#include <iostream>
#include <vector>
#include <string>
#include <chrono>
#include <fstream>
#include <sstream>
#include <iomanip>
#include <functional>
#include <thread>
#include <unordered_map>
#include <stdexcept>
#include <onnxruntime_cxx_api.h>
#if defined(COREML_FACEFUSION_BUILD)
#include <coreml_provider_factory.h>
#endif 

class OnnxBase {
public:
    enum class ComputeMode { CPU, All, CPUAndGPU };
	enum OnnxBaseLogLevel {
        OnnxBaseUNKNOWN = 0,
        OnnxBaseFATAL  = 1,
        OnnxBaseERROR = 2,
        OnnxBaseWARNING = 3,
        OnnxBaseINFO = 4,
        OnnxBaseVERBOSE = 5
	};
	using LoggerCallback = std::function<void(OnnxBase::OnnxBaseLogLevel, const std::string&, void*)>;
	using ProgressCallback = std::function<void(float, const std::string&, void*)>;  // progress (0.0-1.0), message, user_data
    OnnxBase(std::string model_path, LoggerCallback logger = nullptr, void* user_data = nullptr,
             ComputeMode compute_mode = ComputeMode::CPU);
    ~OnnxBase();
	std::vector<Ort::Value> runInferenceWithProgress(Ort::RunOptions& runOptions, 
		const char* const* input_names, const Ort::Value* input, size_t input_count,
		const char* const* output_names, size_t output_count) const;
	void setProgressCallback(ProgressCallback callback, void* user_data = nullptr);
	void setLogLevel(OnnxBaseLogLevel level) {
		m_logLevel = level;
	}
	void logger(OnnxBaseLogLevel severity, const char* category, const char* logid, const char* code_location, const char* message) {
        if (m_LoggerCallback) {
			std::ostringstream oss;
			oss << "[W:" << category << ":" << logid << ", " << code_location << "] "
				<< message
				<< std::endl;
        	std::string logMsg = oss.str();
            m_LoggerCallback(severity,logMsg,m_UserData);
        } else {
            if (severity <= m_logLevel){
				auto now = std::chrono::system_clock::now();
				std::time_t now_c = std::chrono::system_clock::to_time_t(now);
				std::ostringstream oss;
				oss << std::put_time(std::localtime(&now_c), "%F %T")
					<< " [W:" << category << ":" << logid << ", " << code_location << "] "
					<< message
					<< std::endl;
        		std::string logMsg = oss.str();
                std::cout << logMsg;
            }
        }
	}

public:
    Ort::Env env;
	Ort::Session *ort_session = nullptr;
	Ort::SessionOptions sessionOptions = Ort::SessionOptions();
	std::vector<char*> input_names;
	std::vector<char*> output_names;
	std::vector<Ort::AllocatedStringPtr> input_names_ptrs;
    std::vector<Ort::AllocatedStringPtr> output_names_ptrs;
	std::vector<std::vector<int64_t>> input_node_dims; // >=1 outputs
	std::vector<std::vector<int64_t>> output_node_dims; // >=1 outputs
	Ort::MemoryInfo memory_info_handler = Ort::MemoryInfo::CreateCpu(OrtDeviceAllocator, OrtMemTypeCPU);

private:
    OnnxBaseLogLevel ortLogLevel2OnnxBaseLogLevel(OrtLoggingLevel level);
    friend void onnxBaseLogger(OnnxBase * instance, OrtLoggingLevel severity, const char* category, const char* logid, const char* code_location, const char* message);
    OnnxBaseLogLevel m_logLevel = OnnxBaseERROR;
    LoggerCallback m_LoggerCallback = nullptr;
	void* m_UserData = nullptr;
	
	// Progress related members
	ProgressCallback m_ProgressCallback = nullptr;
	void* m_ProgressUserData = nullptr;
	
	// Simple timing history (only keep last few execution times)
	mutable std::vector<double> m_execution_times;
	mutable double m_average_time = 0.0;
};

#endif // ONNX_BASE
